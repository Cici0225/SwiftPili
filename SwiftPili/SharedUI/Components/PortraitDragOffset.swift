import Observation
import QuartzCore

@Observable
@MainActor
final class PortraitDragOffsetBox {
    var y: CGFloat = 0

    @ObservationIgnored var sampleCount = 0
    @ObservationIgnored var bodiesAtBegin: [String: Int] = [:]
    @ObservationIgnored var beganAt: CFTimeInterval = 0
}
