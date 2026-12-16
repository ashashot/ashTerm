@main struct TaskMeterTests {
    static func main() {
        precondition(TaskMeter.share(before: nil, after: 20, simultaneous: 1) == nil)
        precondition(TaskMeter.share(before: 3, after: 2, simultaneous: 1) == nil)
        precondition(TaskMeter.share(before: 3, after: 4, simultaneous: 0) == nil)
        precondition(TaskMeter.share(before: 3, after: .nan, simultaneous: 1) == nil)
        precondition(TaskMeter.share(before: 3, after: 4, simultaneous: 2) == 0.5)
        precondition(TaskMeter.share(before: 3, after: 3, simultaneous: 1) == 0)
        precondition(!TaskMeter.reached(1, limit: 0))
        precondition(TaskMeter.reached(1, limit: 1))
        precondition(TaskMeter.costKey("a", "123") != TaskMeter.costKey("b", "123"))
    }
}
