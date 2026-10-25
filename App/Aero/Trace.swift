import os

enum Trace {
    static let signposter = OSSignposter(subsystem: "ryjm.aero", category: "perf")
}
