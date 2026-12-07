// Isolated executable check, not part of production code. Compiles the real EventBus
// sources that FSEventsMonitor needs, then exercises the live FSEvents callback:
// excluded roots/components must drop at the raw-path stage, accepted files publish.
// Run scripts/check_fs_events.sh after any FSEventsMonitor change. No home directory watch.
#if FSEVENTS_CHECKS
import Foundation
@testable import EventBus

@MainActor
struct FSEventsChecksMain {
    static func main() async {
        let bus = EventBus()
        let base = FileManager.default.temporaryDirectory
            .appendingPathComponent("vitapet-fse-checks-\(UUID().uuidString)", isDirectory: true)
        let noise = base.appendingPathComponent("noise", isDirectory: true)
        let excludedRoot = base.appendingPathComponent("excluded", isDirectory: true)
        for directory in [base, noise, excludedRoot] {
            try! FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        }

        actor Recorder {
            var seen: [String] = []
            func add(_ path: String) { seen.append(path) }
            func contains(_ needle: String) -> Bool { seen.contains { $0.contains(needle) } }
        }
        let recorder = Recorder()
        _ = await bus.subscribe { event in
            guard case let .fileChanged(path, _) = event else { return }
            await recorder.add(path)
        }

        let monitor = FSEventsMonitor(
            paths: [base.path],
            excludedRoots: [excludedRoot.path],
            excludedPathComponents: ["noise"]
        )
        await monitor.start(publishingTo: bus)
        try? await Task.sleep(for: .milliseconds(300))

        try! Data("x".utf8).write(to: base.appendingPathComponent("accepted-marker.txt"))
        try! Data("x".utf8).write(to: noise.appendingPathComponent("skip-marker.txt"))
        try! Data("x".utf8).write(to: excludedRoot.appendingPathComponent("skip-marker.txt"))

        var accepted = false
        for _ in 0..<60 {
            if await recorder.contains("accepted-marker.txt") { accepted = true; break }
            try? await Task.sleep(for: .milliseconds(100))
        }
        precondition(accepted,
                     "accepted file events must publish through the raw pre-filter")
        try? await Task.sleep(for: .milliseconds(1_000))
        let skipped = await recorder.contains("skip-marker.txt")
        precondition(!skipped,
                     "excluded roots and noise components must drop before any syscall work")

        await monitor.stop()
        try? FileManager.default.removeItem(at: base)
        print("PASS: raw pre-filter drops excluded roots/components end to end; accepted events still publish")
    }
}

@main
enum FSEventsChecks {
    @MainActor static func main() async { await FSEventsChecksMain.main() }
}
#endif
