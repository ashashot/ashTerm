@main struct TaskMeterTests {
    static func main() {
        precondition(!TaskMeter.reached(1, limit: 0))
        precondition(TaskMeter.reached(1, limit: 1))
    }
}
