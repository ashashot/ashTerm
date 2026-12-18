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
        """
    }
}
