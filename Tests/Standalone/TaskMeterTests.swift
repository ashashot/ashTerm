@main struct TaskMeterTests {
    static func main() {
        precondition(!TaskMeter.reached(1, limit: 0))
        precondition(TaskMeter.reached(1, limit: 1))
        precondition(TaskMeter.costKey("a", "123") != TaskMeter.costKey("b", "123"))
    }
}
