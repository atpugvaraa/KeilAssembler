import Testing
@testable import KeilAssembler

/// Spec §9 D1: S-suffixed logical ops take C from the barrel shifter.

private func run(_ body: String) throws -> RunResult {
    let source = """
        AREA PROGRAM, CODE, READONLY
        ENTRY
    MAIN
    \(body)
        END
    """
    let result = try Driver().run(source: source, preload: MemoryPreload())
    #expect(result.diagnostics.contains { $0.severity == .error } == false)
    #expect(result.exitCode == 0)
    return result
}

private func flags(_ result: RunResult) -> (n: Bool, z: Bool, c: Bool, v: Bool) {
    let cpsr = result.snapshots.last?.cpsr ?? 0
    return (cpsr & 1 << 31 != 0, cpsr & 1 << 30 != 0, cpsr & 1 << 29 != 0, cpsr & 1 << 28 != 0)
}

/// Counts ones and zeros of R0 through C, then stores both counts at 0x4000.
private func bitCountProgram(load: String, shift: String) -> String {
    """
        LDR   R0, =\(load)
        MOV   R1, #32
        MOV   R2, #0
        MOV   R3, #0
    LOOP
        MOVS  R0, R0, \(shift)
        ADDCS R2, R2, #1
        ADDCC R3, R3, #1
        SUBS  R1, R1, #1
        BNE   LOOP
        LDR   R4, =0x4000
        STR   R2, [R4]
        STR   R3, [R4, #4]
    """
}

@Test func lsrByOneCountsBitsThroughCarry() throws {
    let result = try run(bitCountProgram(load: "0xF3040708", shift: "LSR #1"))
    #expect(result.finalRegisters[2] == 0x0B)
    #expect(result.finalRegisters[3] == 0x15)
    let stores = result.snapshots.filter { $0.storeWidth == 4 }
    #expect(stores.map(\.storeAddress) == [0x4000, 0x4004])
    #expect(stores.map(\.storeValue) == [0x0B, 0x15])
}

@Test func rrxCountsBitsThroughCarry() throws {
    let result = try run(bitCountProgram(load: "0x00401080", shift: "RRX"))
    #expect(result.finalRegisters[2] == 3)
    #expect(result.finalRegisters[3] == 29)
}

@Test func lslByOneShiftsBit31IntoCarry() throws {
    let result = try run("""
        LDR   R1, =0x80000000
        MOVS  R0, R1, LSL #1
    """)
    #expect(result.finalRegisters[0] == 0)
    let f = flags(result)
    #expect(f.z && f.c && !f.n)
}

@Test func lsrByThirtyTwoTakesCarryFromBit31() throws {
    // C is forced to the opposite value first, so "unchanged" would fail.
    let set = try run("""
        ADDS  R6, R6, #0
        LDR   R1, =0x80000000
        MOVS  R0, R1, LSR #32
    """)
    #expect(set.finalRegisters[0] == 0)
    #expect(flags(set).c && flags(set).z)

    let clear = try run("""
        CMP   R6, R6
        LDR   R1, =0x7FFFFFFF
        MOVS  R0, R1, LSR #32
    """)
    #expect(clear.finalRegisters[0] == 0)
    #expect(!flags(clear).c)
}

@Test func rotatedImmediateSetsCarryFromBit31AndKeepsV() throws {
    // ADDS 0x7FFFFFFF + 1 leaves V = 1, C = 0. ANDS must set C and keep V.
    let result = try run("""
        LDR   R7, =0x7FFFFFFF
        ADDS  R7, R7, #1
        LDR   R0, =0xFFFFFFFF
        ANDS  R0, R0, #0xFF000000
    """)
    #expect(result.finalRegisters[0] == 0xFF000000)
    let f = flags(result)
    #expect(f.c && f.v && f.n && !f.z)
}

@Test func unshiftedLogicalOpLeavesCarryAlone() throws {
    let result = try run("""
        CMP   R6, R6
        MOVS  R0, #5
    """)
    #expect(flags(result).c)
}

@Test func addsTakesCarryFromTheAluNotTheShifter() throws {
    // The shifter would carry out 1 (bit 31 of R1); 0 + 2 does not carry.
    let result = try run("""
        LDR   R1, =0x80000001
        ADDS  R0, R2, R1, LSL #1
    """)
    #expect(result.finalRegisters[0] == 2)
    #expect(!flags(result).c)
}

@Test func registerShiftsSaturateLikeArm7() throws {
    let result = try run("""
        LDR   R1, =0x80000001
        MOV   R2, #32
        MOVS  R3, R1, LSL R2
        MOV   R4, #0
        ADDCS R4, R4, #1
        MOV   R2, #33
        MOVS  R5, R1, LSR R2
        ADDCC R4, R4, #2
        MOV   R2, #40
        MOVS  R6, R1, ASR R2
        ADDCS R4, R4, #4
        MOV   R2, #32
        MOVS  R7, R1, ROR R2
        ADDCS R4, R4, #8
        MOV   R2, #0
        CMP   R2, R2
        MOVS  R8, R1, LSR R2
        ADDCS R4, R4, #16
    """)
    #expect(result.finalRegisters[3] == 0)
    #expect(result.finalRegisters[5] == 0)
    #expect(result.finalRegisters[6] == 0xFFFFFFFF)
    #expect(result.finalRegisters[7] == 0x80000001)
    #expect(result.finalRegisters[8] == 0x80000001)
    #expect(result.finalRegisters[4] == 31)
}
