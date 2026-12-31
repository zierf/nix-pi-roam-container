# Pi-Flake

A Nix flake packaging the Pi coding agent CLI and the Pi Roam server for Nix
(`flake.nix`, `modules/pi-container.nix` for the NixOS container setup, `packages/`
with the lock file). Goal: runnable in a native NixOS container.

## Language

- **All project files in English**, consistent with the code and its comments:
  `AGENTS.md`, `.pi/todos/`, `.pi/notes/`, `.pi/plans/` – including
  short notes, todo titles and commit messages for these files.
- Another language only when explicitly requested.

## Git

- **Never push** – absolutely not, even when asked in a commit context.
- **Commit only with explicit permission** from the person in the current conversation.
  Without permission: leave changes prepared/untracked and report the state.

## Notes, Todos and Plans

Project knowledge lives in `.pi/` – every AI working in this project reads and maintains these files:

- `.pi/todos/` – open tasks, **one file per task**, named `short-title.md`
  (the `created:` field in the file carries the date; done ones move to `.pi/todos/done/`)
- `.pi/notes/` – decisions and context, **one file per topic**, named `topic.md`
- `.pi/plans/` – larger plans, **one file per plan**, named `plan-short-title.md`
  (finished ones move to `.pi/plans/done/`)

Rules:

1. Before starting work, read the open todos and plans in `.pi/`.
2. When an idea/task comes up that is not being done now: create a file in `.pi/todos/`
   right away (format see `.pi/todos/_format.md`), with why-not-now and context.
3. Move done todos to `.pi/todos/done/` and set `status: done` in the file – never delete.
   Plans work the same way: finished ones move to `.pi/plans/done/`, `status: done`.
   The `done/` folders keep their contents out of git via a `.gitignore` inside them
   (the same placeholder replaces `.gitkeep`, but can grow rules later):
   the history stays local, the repo stays lean.
4. Record decisions with lasting impact as a note in `.pi/notes/` (what, why, rejected: …).
5. **Verbatim entries:** when turning a chat entry into a file, keep its text
   exactly as given (including punctuation like “…”) – never trim, rephrase, or fill in
   placeholder content the author did not write.
6. **File layout:** the metadata block (`status`, `created`, `context`) comes first,
   then the content – no title by default; an author may add one as the first content
   line if they want.
7. **File names are entry identifiers:** lowercase, only `a-z`, `0-9`, `-` and `_`,
   unique within their kind (`done/` included). The notes board enforces this; an agent
   creating files by hand follows it so every entry stays findable.
