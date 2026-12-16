import Foundation

// Standalone check for InspectorDigest (the app target cannot be imported by the test target).
// Run from the repository root:
//   sed -n '/InspectorDigest begin/,/InspectorDigest end/p' Sources/AshTermApp/Views/SessionInspector.swift \
//     | sed '/^extension InspectorDigest.Item/,/^}/d' > /tmp/digest.swift
//   swiftc -parse-as-library /tmp/digest.swift Tests/Standalone/InspectorDigestTests.swift -o /tmp/digest-check && /tmp/digest-check

typealias Item = InspectorDigest.Item

func item(_ pid: Int32, _ name: String, cpu: Double? = 0, mb: UInt64? = 0, ports: [UInt16] = []) -> Item {
    Item(pid: pid, name: name, cpu: cpu, bytes: mb.map { $0 * 1_048_576 }, ports: ports)
}

@main struct Check {
    static var failures = 0
    static func expect(_ ok: Bool, _ name: String) {
        print(ok ? "ok   " : "FAIL ", name)
        if !ok { failures += 1 }
    }

    static func main() {
        expect(InspectorDigest.topGroups([]).isEmpty, "nothing to show for no processes")

        let items = [item(1, "node", cpu: 10, mb: 100), item(2, "node", cpu: 15, mb: 200),
                     item(3, "python3", cpu: 30, mb: 50), item(4, "zsh", cpu: 1, mb: 5),
                     item(5, "claude", cpu: 5, mb: 900)]
        let top = InspectorDigest.topGroups(items)
        expect(top.map(\.name) == ["python3", "node", "claude"], "top three by CPU")
        expect(top[1].count == 2 && top[1].cpu == 25 && top[1].bytes == 300 * 1_048_576, "processes of one program are added up")

        let tie = InspectorDigest.topGroups([item(1, "a", cpu: 2, mb: 10), item(2, "b", cpu: 2, mb: 20), item(3, "c", cpu: 2, mb: 20)])
        expect(tie.map(\.name) == ["b", "c", "a"], "ties go to memory, then name")

        let noise = InspectorDigest.topGroups([item(1, "idle", cpu: 0.2, mb: 10), item(2, "big", cpu: 0.4, mb: 4000)], limit: 1)
        expect(noise.first?.name == "big", "idle noise does not outrank a memory user")

        let unknown = InspectorDigest.topGroups([item(1, "a", cpu: nil, mb: nil)])
        expect(unknown == [.init(name: "a", count: 1, cpu: 0, bytes: 0)], "unknown numbers count as zero")

        expect(InspectorDigest.topGroups(items, limit: 0).isEmpty, "a zero limit shows nothing")
        expect(InspectorDigest.topGroups(items, limit: 99).count == 4, "a big limit shows every group")

        let owners = InspectorDigest.portOwners([item(1, "node", ports: [3000, 3001]), item(2, "python3", ports: [8000, 3000])])
        expect(owners == [3000: "node", 3001: "node", 8000: "python3"], "each port names its first owner")
        expect(InspectorDigest.portOwners([item(1, "zsh")]).isEmpty, "no ports, no owners")

        if failures > 0 { print("\(failures) failed"); exit(1) }
        print("all passed")
    }
}
