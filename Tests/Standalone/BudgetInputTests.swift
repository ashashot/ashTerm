// sed -n '/BudgetInput begin/,/BudgetInput end/p' Sources/AshTermApp/Views/ProjectDashboard.swift > /tmp/Budget.swift
// swiftc -parse-as-library /tmp/Budget.swift Tests/Standalone/BudgetInputTests.swift -o /tmp/check-budget && /tmp/check-budget
@main struct BudgetInputTests {
    static func main() {
        precondition(BudgetInput.parse("") == .clear)
        precondition(BudgetInput.parse("   ") == .clear)
        precondition(BudgetInput.parse("0") == .clear)
        precondition(BudgetInput.parse("100") == .amount(100))
        precondition(BudgetInput.parse("$120.50") == .amount(120.5))
        precondition(BudgetInput.parse(" 120,5 ") == .amount(120.5))
        precondition(BudgetInput.parse("-5") == .invalid)
        precondition(BudgetInput.parse("ten") == .invalid)
        precondition(BudgetInput.parse("inf") == .invalid)
        precondition(BudgetInput.format(nil) == "")
        precondition(BudgetInput.format(100) == "100")
        precondition(BudgetInput.format(1200.5) == "1200.5")
    }
}
