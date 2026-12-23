import Foundation
import Observation

@Observable
final class Counter {
    private(set) var value = 0

    func increment(by step: Int = 1) {
        value += step
    }

    var label: String {
        value == 1 ? "1 tap" : "\(value) taps"
    }
}
