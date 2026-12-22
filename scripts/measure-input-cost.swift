// Shows what a running copy of mxlt-utils costs while the Mac is in use.
//
//   swift scripts/measure-input-cost.swift [seconds] [process ID]
//
// Read-only and needs no permission. It compares the app's own CPU time with the
// system's input counters once a second. It never sees an event or its contents.
// Move the pointer for part of the run and keep your hands off for the rest.
import AppKit
import Darwin

struct Sample {
    var cpu = 0.0 // Microseconds
    var switches = 0.0
    var wakeups = 0.0
    var moves = 0.0
    var drags = 0.0
    var others = 0.0

    static func - (a: Sample, b: Sample) -> Sample {
        Sample(cpu: a.cpu - b.cpu, switches: a.switches - b.switches, wakeups: a.wakeups - b.wakeups,
               moves: a.moves - b.moves, drags: a.drags - b.drags, others: a.others - b.others)
    }
}

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(2)
}

let numbers = CommandLine.arguments.dropFirst().map { Int32($0) ?? -1 }
guard numbers.count <= 2, numbers.allSatisfy({ $0 > 0 }) else {
    fail("Usage: swift scripts/measure-input-cost.swift [seconds] [process ID]")
}
let seconds = numbers.first ?? 20
let copies = NSRunningApplication.runningApplications(withBundleIdentifier: "com.mxlted.mxlt-utils")
guard let pid = numbers.count == 2 ? numbers[1] : copies.count == 1 ? copies[0].processIdentifier : nil else {
    fail(copies.isEmpty ? "mxlt-utils is not running." : "Several copies are running. Pass the process ID of one.")
}
var timebase = mach_timebase_info_data_t()
mach_timebase_info(&timebase)

func read() -> Sample {
    var usage = rusage_info_v4()
    let result = withUnsafeMutablePointer(to: &usage) {
        $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(pid, RUSAGE_INFO_V4, $0) }
    }
    var task = proc_taskinfo()
    let size = Int32(MemoryLayout<proc_taskinfo>.size)
    guard result == 0, proc_pidinfo(pid, PROC_PIDTASKINFO, 0, &task, size) == size else {
        fail("Process \(pid) can't be measured. It may have quit.")
    }
    func count(_ types: CGEventType...) -> Double {
        types.reduce(0) { $0 + Double(CGEventSource.counterForEventType(.combinedSessionState, eventType: $1)) }
    }
    let ticks = Double(usage.ri_user_time + usage.ri_system_time)
    return Sample(cpu: ticks * Double(timebase.numer) / Double(timebase.denom) / 1_000,
                  switches: Double(task.pti_csw), wakeups: Double(usage.ri_pkg_idle_wkups + usage.ri_interrupt_wkups),
                  moves: count(.mouseMoved), drags: count(.leftMouseDragged),
                  others: count(.keyDown, .flagsChanged, .leftMouseDown, .rightMouseDown, .otherMouseDown, .otherMouseDragged))
}

var rows: [Sample] = []
var last = read()
for _ in 0..<seconds {
    sleep(1)
    let next = read()
    rows.append(next - last)
    last = next
}

func average(_ rows: [Sample], _ key: KeyPath<Sample, Double>) -> Double {
    rows.map { $0[keyPath: key] }.reduce(0, +) / Double(rows.count)
}
func text(_ value: Double) -> String { String(format: "%.1f", value) }

let quiet = rows.filter { $0.moves + $0.drags + $0.others == 0 }
if quiet.isEmpty {
    print("No quiet second. Leave the mouse and keyboard alone for part of the run.")
} else {
    print("Quiet, \(quiet.count) s: \(text(average(quiet, \.cpu) / 1_000)) ms of CPU, \(text(average(quiet, \.wakeups))) wakeups and "
        + "\(text(average(quiet, \.switches))) context switches a second")
}
for (name, key, other) in [("pointer move", \Sample.moves, \Sample.drags), ("left drag", \.drags, \.moves)] {
    let busy = rows.filter { $0[keyPath: key] > 20 && $0[keyPath: other] < $0[keyPath: key] / 20 && $0.others < 3 }
    guard !busy.isEmpty else { continue }
    let events = average(busy, key)
    var line = "\(text(events)) \(name)s a second, \(busy.count) s: \(text(average(busy, \.cpu) / 1_000)) ms of CPU a second"
    if !quiet.isEmpty {
        line += ", \(text((average(busy, \.cpu) - average(quiet, \.cpu)) / events)) µs for each \(name)"
    }
    print(line)
}
