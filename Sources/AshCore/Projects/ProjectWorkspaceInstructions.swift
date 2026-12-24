/// The working-folder rule included in project agent prompts.
public enum ProjectWorkspaceInstructions {
    public static func text(root: String) -> String {
        """
        ## Working folder

        Your working folder is \(root). Stay inside it: do not read, search, create or change files outside it, \
        including through symbolic links that lead out of it. If a task needs a file from outside the working \
        folder, ask the user to provide it inside the working folder.

        Keep the project's structure: services in their own folders (`server/`, `web/`, `db/`, `services/<name>/`), \
        build output in `build/` or `.build/`, git worktrees in `.worktrees/`, rules in `docs/RULES.md`. When you \
        add a new service, create its folder inside the project and list it in `docs/STRUCTURE.md`; never create \
        project folders next to the working folder.

        Keep the project's Services tab in ashTerm complete: it lists every command that has to keep running for \
        the project to work locally, such as a dev server, an API, a worker or a database. When you create a \
        project, and whenever you add, change or remove such a service, update the list before you report the work \
        as done:
        - `ashterm services`: what is listed now;
        - `ashterm services add NAME "COMMAND" [--folder PATH] [--port N]`: add a service, or update the one with \
        that name. PATH is relative to the project; give the port when the service has one;
        - `ashterm services remove NAME`: take out a service that is gone.
        The command must stay in the foreground (`docker compose up` without `-d`) and must not contain secrets. \
        Try it before you add it. Listing a service does not start it: the user does that in the tab.
        """
    }
}
