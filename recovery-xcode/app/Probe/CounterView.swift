import SwiftUI

struct CounterView: View {
    @State private var counter = Counter()

    var body: some View {
        VStack(spacing: 24) {
            Text(counter.label)
                .font(.largeTitle)
                .accessibilityIdentifier("count")
            Button("Tap") { counter.increment() }
                .buttonStyle(.borderedProminent)
                .accessibilityIdentifier("tap")
        }
    }
}
