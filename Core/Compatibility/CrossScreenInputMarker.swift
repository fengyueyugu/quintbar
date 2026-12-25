import Foundation

/// Identifies CGEvent records synthesized by QuintBar's own Thunderbolt
/// CrossScreen injector. Callers must also verify that
/// `eventSourceUnixProcessID == getpid()` before trusting this marker.
enum CrossScreenInputMarker {
    static let value: Int64 = 0x514243534B4559 // QBCSKEY
}
