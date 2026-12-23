import Foundation

/// One sampled point of a server's process tree (every 2 s).
struct MetricPoint: Identifiable, Sendable {
    let id: Int                 // monotonic tick index (also the chart X value)
    let treeCPU: Double         // per-core %, can exceed 100 (one pinned core ≈ 100)
    let treeMem: Double         // bytes
}
