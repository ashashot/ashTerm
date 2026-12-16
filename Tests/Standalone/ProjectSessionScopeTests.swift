// sed -n '/^enum ProjectSessionScope {/,/^}/p' Sources/AshTermApp/Views/ProjectDashboard.swift > /tmp/Scope.swift
// swiftc -parse-as-library /tmp/Scope.swift Tests/Standalone/ProjectSessionScopeTests.swift -o /tmp/check-scope && /tmp/check-scope
@main struct ProjectSessionScopeTests {
    static func main() {
        let roots = ["/projects/a": "app", "/projects/a/lib": "library", "/work/app": "app"]
        func owner(_ directory: String, _ assigned: String? = nil) -> String? {
            ProjectSessionScope.owner(directory: directory, assigned: assigned, roots: roots)
        }
        precondition(owner("/projects/a") == "app")
        precondition(owner("/projects/a/lib/src") == "library")
        precondition(owner("/projects/a/lib", "app") == "app")
        precondition(owner("/projects/another") == nil)
        precondition(owner("/work/app/tests") == "app")
        precondition(owner("/other", "app") == "app")
    }
}
