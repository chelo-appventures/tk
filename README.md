# tk - Minimalist Task Manager

`tk` is a lightweight command-line tool written in Bash for managing tasks and projects using Markdown files. It is designed to be fast, visual, and compatible with terminal-based workflows.

## 🚀 Features

- **Visual Overview:** Quickly see your current focus and the status of your projects.
- **FZF-powered Workflow:** Interactive selection of projects and tasks.
- **Native Markdown:** All tasks are `.md` files, allowing you to use any text editor.
- **Organized Structure:** Automatic classification into `backlog`, `review`, `blocked`, and `done`.
- **Trello-like Board:** `tk board` renders every project as a Kanban board (HTML) with live drag & drop.

## 🛠 Requirements

For `tk` to function correctly, you need the following installed:

- **Bash** (v4+)
- [**fzf**](https://github.com/junegunn/fzf): For interactive searching.
- [**bat**](https://github.com/sharkdp/bat): For task previews (optional but recommended).
- [**Neovim (nvim)**](https://neovim.io/): As the default editor for tasks.
- **Python 3** (standard library only): Required by `tk board` and `tk review` (`diffcomm.py`).

## 📂 Directory Structure

The script expects your tasks directory to be at `$HOME/tasks` with the following structure:

```text
~/tasks/
├── .templates/
│   └── task.md         # Base template for new tasks
├── 00_WORKING/         # Symbolic links to active tasks
├── Project_A/
│   ├── backlog/
│   ├── review/
│   ├── blocked/
│   └── done/
└── Project_B/
    └── ...
```

## ⌨️ Usage

### `tk init`
Sets up the directory structure in `~/tasks`, creates a default task template, and links the script to `~/bin/tk`.

### `tk proj {project_name}`
Creates the necessary folder structure (`backlog`, `review`, `blocked`, `done`) for a new project within `~/tasks`.

### `tk status`
Shows a summary of what you have in `00_WORKING` (your current focus) and a task count by status for each active project.
Tasks are listed **ordered by ticket ID** (numeric aware) by default; use `--order-by-file` for
creation-date order. It also accepts `--project {name}` to narrow the summary to one project.

### `tk list [board] [options]`
Lists the tasks of a single *board* (i.e. one status column of the Kanban board) across every project.

| Board | Content |
| --- | --- |
| `backlog` | tasks sitting in the `backlog/` folder of every project |
| `review` | tasks sitting in the `review/` folder of every project |
| `blocked` | tasks sitting in the `blocked/` folder of every project |
| `done` | tasks sitting in the `done/` folder of every project |
| `working` | tasks linked in `00_WORKING` (your current focus) |
| `all` | every task of every project |

```bash
tk list                       # same as `tk status` (summary of every project / every board)
tk list done                  # every task in a 'done' folder
tk list review --order-by-id  # ordered by ticket ID (this is the default)
tk list working               # what you are working on right now
tk list backlog --project tructa-adm
tk list all --plain           # machine readable TSV (id, project, status, path, title)
```

| Option | Description |
| --- | --- |
| `--order-by-id` | Sort by ticket ID — **this is the default**. The sort is *numeric aware*, so `...-6` comes before `...-54` (same rule used by `tk board`). Tasks without an ID are listed last. |
| `--order-by-file` | Sort by filename instead (i.e. creation date order). |
| `--project {name}` | Restrict the output to a single project. |
| `--plain` | Machine readable output (TSV, no colors) — handy for agents and scripts. |

The summary view (`tk list` / `tk status`, the one showing *every* board of every project) uses
the same ordering and shows the ticket ID next to each task:

```text
📂 tructa-adm
  [done]:       25
    - TRUCTA-ADM-1   Initialize repo with TypeScript + lint + formatter
    - TRUCTA-ADM-2   Scaffold backend workspace (Node + Express + TS)
    - TRUCTA-ADM-10  Define DailyCageLog entity + computed-field DB validations
```

Aliases are accepted too: `todo` → `backlog`, `work`/`current`/`wip` → `working`,
`completed` → `done`, `ls` → `list`.

### `tk context [project] [--clear]`
Manages the **project context file**: a tiny marker (`.tk-context`) that tells `tk` which
project you are working on. When the file is found in the current folder — or in any
parent folder, up to `~/tasks` or `~` — `tk list` is automatically scoped to that project.

```bash
tk context                  # show the context that applies here
tk context tructa-adm       # create ./.tk-context pointing to tructa-adm
tk context --clear          # remove the context file of the current folder
```

The file may contain the project name explicitly:

```text
tructa-adm
```

…or be left empty, in which case the project is derived from the folder that owns the file
(the closest ancestor with `backlog/`, `review/`, `blocked/` or `done/` inside `~/tasks`).

| Situation | Result |
| --- | --- |
| `cd ~/tasks/tructa-adm && tk list done` | only the `done` tasks of `tructa-adm` |
| `cd ~/tasks/tructa-adm/backlog && tk list` | summary of `tructa-adm` only |
| `tk list done --project other` | explicit `--project` always wins over the context |
| context points to a missing project | warning, listing falls back to every project |

> `.tkproject` is accepted as an alternative file name.

### `tk new`
Creates a new task from the template in the `backlog` directory of a selected project. Prompts for a "slug" for the filename.

### `tk work`
Allows you to select a task from any project to create a symbolic link in `00_WORKING`, marking it as your current priority.

### `tk review [subcommand]`
Move a task to the `review/` folder of its project (when run without subcommands), or manage ticket diff reviews using `diffcomm`:

```bash
# Initialize a review .diffc file for a ticket
tk review init PROJ-123 [change1] [change2]

# Display diff with document line numbers on the left margin
tk review show PROJ-123 -n

# Add a comment using physical document line number (e.g., line 8 from `show -n`)
tk review comment PROJ-123 8 --author HUMAN --text "Check validity logic"

# Or add a comment using --file and --line
tk review comment PROJ-123 --file src/app.py --line +12 --author HUMAN --text "Review line 12"

# Reply to an existing comment (e.g. at line 9)
tk review reply PROJ-123 9 --author AI --text "Resolved"

# List all comments in tabular summary format
tk review list PROJ-123

# Export clean patch without blockquote comments
tk review strip PROJ-123 -o clean.patch

# Validate diff syntax and hunk line header counts
tk review validate PROJ-123
```

### `tk new [project] [slug] [title]` or `tk --new`
Creates a new task. If `project` and `slug` are provided, runs non-interactively without `fzf` or `nvim` prompts.

The file keeps the usual `YYYYMMDD-slug.md` name. The ticket ID is detected from the slug
(`PROJ-123-implement-auth` → `PROJ-123`) and stored in the task metadata, so `tk list` can
render one clean line per task:

```markdown
# Task: [PROJ-123] Implement OAuth Login

- **ID:** PROJ-123
- **Status:** #backlog
- **Created:** 2026-11-30
- **Project:** proj
```

```text
- PROJ-123  Implement OAuth Login
```

### `tk work [task-query]` or `tk --work`
Links a task to `00_WORKING`. If `task-query` (e.g. ticket ID, slug, or file path) is provided, runs non-interactively without `fzf`.

### `tk review [task-query]` or `tk --review`
Moves a task to `review/`. If `task-query` is provided, runs non-interactively without `fzf`.

### `tk done [task-query]` or `tk --done`
Moves a task to `done/`. If `task-query` is provided, runs non-interactively without `fzf`.

### `tk archive [task-query]` or `tk --archive`
Moves a completed task to `99_ARCHIVE/<project>/`. When run interactively, prioritizes `done/` tasks in `fzf`.

### `tk blocked [task-query]` or `tk --blocked`
Moves a task to `blocked/`. If `task-query` is provided, runs non-interactively without `fzf`.

### `tk open [task-query]` or `tk --open`
Views or opens a task. When run non-interactively (e.g. by an AI agent), prints the task content to stdout.

### `tk board [project] [options]`
Renders `~/tasks` as a Trello-like board — one Kanban board per project, with the four
status folders as columns (`backlog` → `review` → `blocked` → `done`).

```bash
tk board                      # build the board (default: ~/.tk/board/index.html)
tk board --open               # build it and open it in the browser
tk board tructa-adm           # only one project
tk board --out /tmp/b.html    # custom output path
tk board serve                # live mode (see below)
tk board serve --port 9000    # live mode on a different port
```

**Static mode** writes a single self-contained HTML file (no server, no dependencies,
works offline). Features:

- Board tabs per project + an "All projects" view.
- Columns = the status folders; card counts per column.
- Click a card for a full modal (description, plan, TODO checklist, notes, references).
- Task ID / phase chips, TODO progress bar, creation date.
- Search box (`/` to focus), dark/light theme (`?theme=light` also works), deep links:
  `#project=NAME` and `#card=PROJECT/FILE`.

**Live mode** (`tk board serve`) starts a local server on `http://127.0.0.1:8765` and
enables **drag & drop**: dropping a card in another column physically moves the
markdown file, exactly like `tk review|done|blocked|backlog` does (including the
`00_WORKING` symlink cleanup). The modal also gets action buttons to move a card or
pin it to `00_WORKING` (`tk work`).

> `tk board serve` binds to `127.0.0.1` only — it is meant to run on your own machine.
> It moves real files under `~/tasks`, so keep an eye on what you drop.

---

## 🤖 AI Agent Non-Interactive Automation Guide

All commands support direct positional parameters and `--flag` aliases for scripting and AI agents:

```bash
# Create task non-interactively
tk --new MyProject PROJ-123-implement-auth "Implement OAuth Login"

# Focus on task
tk --work PROJ-123

# Read task contents
tk --open PROJ-123

# Move task across statuses
tk --review PROJ-123
tk --done PROJ-123
tk --blocked PROJ-123

# Inspect a board (non-interactive)
tk list done
tk list working --order-by-id
tk list all --plain

# Scope the listing to the project of the current folder
tk context tructa-adm
tk list done
```

### `tk push {project} {user@host}`
Pushes the content of a local project to the same path on a remote server (`~/tasks/{project}`). Example: `tk push my-project user@server`

### `tk pull {project} {user@host}`
Pulls the content of a remote project from the same path on a remote server (`~/tasks/{project}`) to your local tasks directory. Example: `tk pull my-project user@server`

## 🔧 Installation

1. Clone this repository:
   ```bash
   git clone https://github.com/your-user/tk.git
   cd tk
   ```
2. Grant execution permissions to the script and initialize it:
   ```bash
   chmod +x tk.sh
   ./tk.sh init
   ```
3. Ensure that `~/bin` is in your `$PATH`. If it isn't, add this to your `.zshrc` or `.bashrc`:
   ```bash
   export PATH="$HOME/bin:$PATH"
   ```
