@main
struct Hello {
    static func twice(_ n: Int) async -> Int { n * 2 }

    static func main() async {
        let sum = await withTaskGroup(of: Int.self) { group in
            for n in 1...10 { group.addTask { await twice(n) } }
            return await group.reduce(0, +)
        }
        print("sum \(sum)", ["a": 1.5].map { "\($0.key)=\($0.value)" })
    }
}
