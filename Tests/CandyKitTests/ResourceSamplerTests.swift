import XCTest
@testable import CandyKit

final class ResourceSamplerTests: XCTestCase {
    func testParseAggregatesSelfAndDescendantsOnly() {
        let ps = """
          100     1  20480  1.5 /Applications/Candy.app/Contents/MacOS/Candy
          101   100  10240  0.5 /Applications/Candy.app/Contents/Resources/bin/kiwi
          102   101   5120  0.2 /usr/bin/helper
          200     1   4096  0.1 /usr/bin/other
        """
        let snap = ResourceSampler.parse(psOutput: ps, selfPID: 100)
        XCTAssertEqual(snap.rows.map(\.name), ["Candy", "kiwi"])
        XCTAssertEqual(snap.rows[0].role, "APP")
        XCTAssertEqual(snap.rows[0].memoryBytes, 20480 * 1024)
        XCTAssertEqual(snap.rows[0].cpuPercent, 1.5, accuracy: 0.001)
        XCTAssertEqual(snap.rows[1].role, "CLI")
        // kiwi groups its helper descendant.
        XCTAssertEqual(snap.rows[1].memoryBytes, (10240 + 5120) * 1024)
        XCTAssertEqual(snap.rows[1].cpuPercent, 0.7, accuracy: 0.001)
        XCTAssertEqual(snap.totalMemoryBytes, (20480 + 10240 + 5120) * 1024)
        XCTAssertEqual(snap.totalCPUPercent, 2.2, accuracy: 0.001)
        XCTAssertFalse(snap.rows.contains { $0.name == "other" })
    }

    /// A recycled pid (or malformed ps output) can repeat a pid line; the
    /// parser used to trap on Dictionary(uniqueKeysWithValues:).
    func testParseDuplicatePidLinesDoesNotTrap() {
        let ps = """
          100     1  20480  1.5 /Applications/Candy.app/Contents/MacOS/Candy
          101   100  10240  0.5 /Applications/Candy.app/Contents/Resources/bin/kiwi
          101   100  10240  0.5 /Applications/Candy.app/Contents/Resources/bin/kiwi
          100     1  20480  1.5 /Applications/Candy.app/Contents/MacOS/Candy
        """
        let snap = ResourceSampler.parse(psOutput: ps, selfPID: 100)
        XCTAssertEqual(snap.rows.map(\.name), ["Candy", "kiwi"])
        XCTAssertEqual(snap.totalMemoryBytes, (20480 + 10240) * 1024)
        // A self-loop (ppid == pid) must not spin forever.
        let loop = """
          100   100  20480  1.5 /Applications/Candy.app/Contents/MacOS/Candy
          101   101  10240  0.5 /Applications/Candy.app/Contents/Resources/bin/kiwi
        """
        let snap2 = ResourceSampler.parse(psOutput: loop, selfPID: 100)
        XCTAssertEqual(snap2.rows.map(\.name), ["Candy"])
        // A parent cycle among children must not loop forever either.
        let cycle = """
          100     1  20480  1.5 /Applications/Candy.app/Contents/MacOS/Candy
          101   100  10240  0.5 /kiwi
          102   103   5120  0.2 /helper-a
          103   102   5120  0.2 /helper-b
        """
        let snap3 = ResourceSampler.parse(psOutput: cycle, selfPID: 100)
        XCTAssertTrue(snap3.rows.contains { $0.name == "Candy" })
    }

    func testParseMissingSelfReturnsEmpty() {
        let ps = "  200     1   4096  0.1 /usr/bin/other\n"
        XCTAssertEqual(ResourceSampler.parse(psOutput: ps, selfPID: 999), .empty)
        XCTAssertEqual(ResourceSampler.parse(psOutput: "", selfPID: 100), .empty)
    }

    func testBuildUsesFootprintAndCPUDeltaLikeActivityMonitor() {
        let ps = """
          100     1  20480  1.5 /Applications/Candy.app/Contents/MacOS/Candy
          101   100  10240  0.5 /Applications/Candy.app/Contents/Resources/bin/kiwi
          102   101   5120  0.2 /usr/bin/helper
        """
        let procs = ResourceSampler.parseProcs(ps)
        let usage: [Int32: ResourceSampler.Usage] = [
            100: .init(footprintBytes: 100 * 1024 * 1024, cpuTimeNs: 1_000_000_000),
            101: .init(footprintBytes: 6 * 1024 * 1024, cpuTimeNs: 500_000_000),
            102: .init(footprintBytes: 1 * 1024 * 1024, cpuTimeNs: 100_000_000),
        ]
        let snap = ResourceSampler.build(
            procs: procs, selfPID: 100, usage: usage,
            cpuDelta: [100: 12.5, 101: 3.0, 102: 0.5], labels: [101: "会话A"]
        )
        // Memory is phys_footprint, not RSS.
        XCTAssertEqual(snap.rows[0].memoryBytes, 100 * 1024 * 1024)
        // kiwi row sums its helpers' footprints and CPU deltas.
        XCTAssertEqual(snap.rows[1].memoryBytes, 7 * 1024 * 1024)
        XCTAssertEqual(snap.rows[1].cpuPercent, 3.5, accuracy: 0.001)
        XCTAssertEqual(snap.rows[1].label, "会话A")
        XCTAssertEqual(snap.totalMemoryBytes, 107 * 1024 * 1024)
        XCTAssertEqual(snap.totalCPUPercent, 16.0, accuracy: 0.001)
    }

    func testUsageReadsLiveProcess() {
        let u = ResourceSampler.usage(of: ProcessInfo.processInfo.processIdentifier)
        XCTAssertNotNil(u)
        XCTAssertGreaterThan(u?.footprintBytes ?? 0, 0)
        XCTAssertNil(ResourceSampler.usage(of: 0))
    }

    func testFormatting() {
        XCTAssertEqual(ResourceSampler.formatBytes(218 * 1024 * 1024), "218 MB")
        XCTAssertEqual(ResourceSampler.formatBytes(1536 * 1024 * 1024), "1.50 GB")
        XCTAssertEqual(ResourceSampler.formatBytes(512 * 1024), "512 KB")
        XCTAssertEqual(ResourceSampler.formatCPU(3.4), "3.4%")
        XCTAssertEqual(ResourceSampler.formatCPU(-1), "0.0%")
    }
}
