import Foundation
import Darwin

// Drive one read per reply without touching SMC or requiring administrator access.
func footprint() -> UInt64 {
    var usage = rusage_info_v2()
    let status = withUnsafeMutablePointer(to: &usage) {
        $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) {
            proc_pid_rusage(getpid(), RUSAGE_INFO_V2, $0)
        }
    }
    precondition(status == 0)
    return usage.ri_phys_footprint
}

let pipe = Pipe()
let writer = pipe.fileHandleForWriting
let row = Data("{\"model\":\"Test\",\"custom\":false,\"fans\":[],\"temperature\":42}\n".utf8)
let split = row.count / 2
writer.write(Data("invalid\n".utf8) + row + row.prefix(split))
var count = 0
var warm: UInt64 = 0
let rounds = 4096
FanTelemetryReader.read(from: pipe.fileHandleForReading) { sample in
    count += 1
    precondition(sample.temperature == 42 && sample.model == "Test")
    if count == 128 { warm = footprint() }
    if count == 128 + rounds {
        let end = footprint()
        // Check before EOF, while the utility queue's outer pool is still alive.
        precondition(end < warm + 8 * 1024 * 1024, "Telemetry buffers retained across reads")
        print("Fan telemetry: \(rounds) reads, footprint delta \(Int64(end) - Int64(warm)) bytes")
        try! writer.close()
    } else {
        writer.write(count == 1 ? Data(row.dropFirst(split)) : row)
    }
}
precondition(count == 128 + rounds)
