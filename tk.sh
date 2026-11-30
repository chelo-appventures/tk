#!/bin/bash

# Configuration
# Resolve the real path of the script to find relative files
SOURCE="${BASH_SOURCE[0]}"
while [ -L "$SOURCE" ]; do
  DIR="$(cd -P "$(dirname "$SOURCE")" >/dev/null 2>&1 && pwd)"
  SOURCE="$(readlink "$SOURCE")"
  [[ $SOURCE != /* ]] && SOURCE="$DIR/$SOURCE"
done
SCRIPT_DIR="$(cd -P "$(dirname "$SOURCE")" >/dev/null 2>&1 && pwd)"

TASKS_DIR="$HOME/tasks"
TEMPLATE="$TASKS_DIR/.templates/task.md"
WORKING_DIR="$TASKS_DIR/00_WORKING"

# Context files: when one is found in the current folder (or any parent up to
# ~/tasks / ~), the project it points to becomes the default scope of `tk list`.
TK_CONTEXT_FILES=".tk-context .tkproject"

# Colors
BLUE='\033[0;34m'
GREEN='\033[0;32m'
YELLOW='\033[0;33m'
RED='\033[0;31m'
MAGENTA='\033[0;35m'
NC='\033[0m'

# --- SUBCOMMANDS ---

# Helper: print the tasks of a status folder, ordered by ticket ID (default)
# or by filename. Each line looks like:  <ID>  <slug>
list_status_tasks() {
  local folder="$1" order_by="${2:-id}"
  local records
  records=$(mktemp "${TMPDIR:-/tmp}/tk-status.XXXXXX") || return 1

  find "$folder" -name "*.md" 2>/dev/null | while read -r f; do
    local id title slug flag=0
    local meta
    meta=$(read_task_meta "$f")
    id=$(printf '%s' "$meta" | cut -f1)
    title=$(printf '%s' "$meta" | cut -f3)
    slug=$(basename "$f" .md)
    [ -n "$title" ] || title="$slug"
    [ -n "$id" ] || flag=1
    printf '%s\t%s\t%s\n' "$flag" "$id" "$title" >>"$records"
  done

  if [ "$order_by" = "file" ]; then
    LC_ALL=C sort -t$'\t' -k3,3 "$records"
  else
    LC_ALL=C sort -t$'\t' -k1,1 -k2,2V -k3,3 "$records"
  fi | awk -F'\t' '
    {
      n++
      if ($2 == "") { ids[n] = ""; slug[n] = $3 }
      else { ids[n] = $2; slug[n] = $3 }
      if (length(ids[n]) > wid) wid = length(ids[n])
    }
    END {
      for (i = 1; i <= n; i++) {
        if (ids[i] == "") printf "    - %s\n", slug[i]
        else printf "    - %-*s  %s\n", wid, ids[i], slug[i]
      }
    }
  '

  rm -f "$records"
}

# 1. STATUS: View project summary (optionally restricted to a single project)
cmd_status() {
  local only_project="" order_by="id"

  while [ $# -gt 0 ]; do
    case "$1" in
      --order-by-id | --order-by | --id) order_by="id"; shift ;;
      --order-by-file | --order-by-name | --file | --name) order_by="file"; shift ;;
      --project | --proj)
        if [ $# -lt 2 ]; then
          echo -e "${RED}Error: --project requires a project name${NC}"
          return 1
        fi
        only_project="$2"
        shift 2
        ;;
      *) shift ;;
    esac
  done

  echo -e "${MAGENTA}🚀 CURRENT FOCUS${NC}"
  local focus_records
  focus_records=$(mktemp "${TMPDIR:-/tmp}/tk-focus.XXXXXX" 2>/dev/null) || focus_records=""
  if [ -n "$focus_records" ]; then
    find "$WORKING_DIR" -name "*.md" 2>/dev/null | while read -r f; do
      local id slug proj="" flag=0
      if [ -L "$f" ]; then
        local target=$(readlink "$f")
        proj=$(basename $(dirname $(dirname "$target")))
        if [ -n "$only_project" ] && [ "$proj" != "$only_project" ]; then
          continue
        fi
      fi
      local meta
      meta=$(read_task_meta "$f")
      id=$(printf '%s' "$meta" | cut -f1)
      slug=$(printf '%s' "$meta" | cut -f3)
      [ -n "$slug" ] || slug=$(basename "$f" .md)
      [ -n "$id" ] || flag=1
      printf '%s\t%s\t%s\t%s\n' "$flag" "$id" "$slug" "$proj" >>"$focus_records"
    done
    if [ "$order_by" = "file" ]; then
      LC_ALL=C sort -t$'\t' -k3,3 "$focus_records"
    else
      LC_ALL=C sort -t$'\t' -k1,1 -k2,2V -k3,3 "$focus_records"
    fi | awk -F'\t' -v green="$GREEN" -v blue="$BLUE" -v nc="$NC" '
      {
        n++
        ids[n] = $2
        slug[n] = $3
        proj[n] = $4
        if (length(ids[n]) > wid) wid = length(ids[n])
      }
      END {
        for (i = 1; i <= n; i++) {
          if (proj[i] != "") printf "  %s→%s %-*s  %s%s\n", green, nc, wid, (ids[i] == "" ? slug[i] : ids[i]), blue, slug[i] " [" proj[i] "]" nc
          else printf "  %s→%s %-*s  %s%s\n", green, nc, wid, (ids[i] == "" ? slug[i] : ids[i]), blue, slug[i] nc
        }
      }
    '
    rm -f "$focus_records"
  fi

  echo -e "\n${BLUE}=== ACTIVE PROJECTS ===${NC}"
  find "$TASKS_DIR" -maxdepth 1 -type d \
    -not -path "$TASKS_DIR" -not -path "*/.*" \
    -not -path "*00_WORKING*" -not -path "*99_ARCHIVE*" \
    -not -path "$TASKS_DIR/reviews" -not -path "$TASKS_DIR/review" -not -path "$TASKS_DIR/done" |
    sort | while read -r project; do

    if [ -n "$only_project" ] && [ "$(basename "$project")" != "$only_project" ]; then
      continue
    fi

    echo -e "${YELLOW}📂 $(basename "$project")${NC}"
    for s in "backlog" "review" "blocked" "done"; do
      local folder="$project/$s"
      if [ -d "$folder" ]; then
        local count=$(find "$folder" -name "*.md" 2>/dev/null | wc -l)
        if [ "$count" -gt 0 ]; then
          echo -e "  [${s}]: $count"
          list_status_tasks "$folder" "$order_by"
        fi
      fi
    done
    echo ""
  done
}

# --- LIST: show the tasks of a board (status column) ---

# Canonical boards and their accepted aliases
normalize_board() {
  case "$(echo "$1" | tr '[:upper:]' '[:lower:]')" in
    backlog | todo | to-do) echo "backlog" ;;
    review | reviewing | in-review) echo "review" ;;
    blocked | block | stuck) echo "blocked" ;;
    done | complete | completed | finished) echo "done" ;;
    working | work | current | wip | in-progress | inprogress) echo "working" ;;
    all | every | all-boards) echo "all" ;;
    *) echo "" ;;
  esac
}

# Helper: resolve a (possibly symlinked) path to its real location
resolve_real_path() {
  local path="$1" target=""
  if [ -L "$path" ]; then
    target=$(readlink "$path" 2>/dev/null)
  fi
  [ -n "$target" ] || { echo "$path"; return 0; }
  case "$target" in
    /*) echo "$target" ;;
    *) echo "$(cd -P "$(dirname "$path")" 2>/dev/null && printf '%s/%s' "$(pwd -P)" "$target")" ;;
  esac
}

# Helper: read id / status / title out of a task markdown file
read_task_meta() {
  awk '
    BEGIN { id = ""; status = ""; title = "" }
    {
      if (title == "" && $0 ~ /^#+[[:space:]]/) {
        t = $0
        sub(/^#+[[:space:]]+/, "", t)
        sub(/^[Tt][Aa][Ss][Kk]:[[:space:]]*/, "", t)
        if (match(t, /^\[[^]]+\]/)) {
          if (id == "") id = substr(t, RSTART + 1, RLENGTH - 2)
          t = substr(t, RSTART + RLENGTH)
          sub(/^[[:space:]]+/, "", t)
        }
        title = t
        gsub(/\t/, " ", title)
        next
      }
      if (id == "" && $0 ~ /^-[[:space:]]+\*\*[Ii][Dd]\*\*:/) {
        v = $0
        sub(/^.*\*\*[Ii][Dd]\*\*:[[:space:]]*/, "", v)
        sub(/[[:space:]]+$/, "", v)
        id = v
        next
      }
      if (status == "" && $0 ~ /^-[[:space:]]+\*\*[Ss][Tt][Aa][Tt][Uu][Ss]\*\*:/) {
        v = $0
        sub(/^.*\*\*[Ss][Tt][Aa][Tt][Uu][Ss]\*\*:[[:space:]]*/, "", v)
        sub(/^#+[[:space:]]*/, "", v)
        sub(/[[:space:]]+$/, "", v)
        status = tolower(v)
        next
      }
    }
    END { printf "%s\t%s\t%s\n", id, status, title }
  ' "$1" 2>/dev/null
}

# Helper: append one task record (TSV) to the collection file
# fields: has_id | id | project | status | path | title | filename
add_task_record() {
  local out="$1" file="$2" project="$3" status="$4"
  local meta id mstatus title flag=0

  meta=$(read_task_meta "$file")
  id=$(printf '%s' "$meta" | cut -f1)
  mstatus=$(printf '%s' "$meta" | cut -f2)
  title=$(printf '%s' "$meta" | cut -f3)

  [ -n "$title" ] || title=$(basename "$file" .md)
  [ -n "$status" ] || status="$mstatus"
  [ -n "$status" ] || status="?"
  [ -n "$id" ] || flag=1

  printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\n' \
    "$flag" "$id" "$project" "$status" "$file" "$title" "$(basename "$file")" >>"$out"
}

# Helper: collect every task of a board into a TSV file
collect_board_tasks() {
  local board="$1" project_filter="$2" out="$3"
  : >"$out"

  local proj_dir base status dir f link real proj

  for proj_dir in "$TASKS_DIR"/*/; do
    proj_dir="${proj_dir%/}"
    [ -d "$proj_dir" ] || continue
    base=$(basename "$proj_dir")
    case "$base" in
      .* | 00_* | 99_* | reviews | review | done) continue ;;
    esac
    if [ -n "$project_filter" ] && [ "$base" != "$project_filter" ]; then
      continue
    fi

    for status in backlog review blocked done; do
      [ "$board" = "all" ] || [ "$board" = "$status" ] || continue
      dir="$proj_dir/$status"
      [ -d "$dir" ] || continue
      for f in "$dir"/*.md; do
        [ -f "$f" ] || continue
        add_task_record "$out" "$f" "$base" "$status"
      done
    done
  done

  # 00_WORKING holds symlinks to the real task files
  if [ "$board" = "working" ]; then
    [ -d "$WORKING_DIR" ] || return 0
    for link in "$WORKING_DIR"/*.md; do
      [ -e "$link" ] || continue
      real=$(resolve_real_path "$link")
      [ -f "$real" ] || continue
      proj=$(basename "$(dirname "$(dirname "$real")")")
      if [ -n "$project_filter" ] && [ "$proj" != "$project_filter" ]; then
        continue
      fi
      add_task_record "$out" "$real" "$proj" "working"
    done
  fi
}

show_list_help() {
  echo -e "${BLUE}tk list${NC}"
  echo -e "Usage: tk list [board] [options]\n"
  echo -e "Boards:"
  echo -e "  ${GREEN}backlog${NC}   tasks sitting in the 'backlog' folder of every project"
  echo -e "  ${GREEN}review${NC}    tasks sitting in the 'review' folder of every project"
  echo -e "  ${GREEN}blocked${NC}   tasks sitting in the 'blocked' folder of every project"
  echo -e "  ${GREEN}done${NC}      tasks sitting in the 'done' folder of every project"
  echo -e "  ${GREEN}working${NC}   tasks linked in 00_WORKING (your current focus)"
  echo -e "  ${GREEN}all${NC}       every task of every project"
  echo -e "\nOptions:"
  echo -e "  ${YELLOW}--order-by-id${NC}      sort by ticket ID (default, numeric aware: ...-6 before ...-54)"
  echo -e "  ${YELLOW}--order-by-file${NC}    sort by filename instead (creation date order)"
  echo -e "  ${YELLOW}--project${NC} {name}   only tasks of a single project"
  echo -e "  ${YELLOW}--plain${NC}           machine readable output (TSV, no colors)"
  echo -e "\nContext:"
  echo -e "  ${MAGENTA}tk list${NC} is automatically scoped to the project of the nearest"
  echo -e "  context file (.tk-context) found in the current folder or any parent."
  echo -e "  ${GREEN}tk context {project}${NC} creates one, ${GREEN}tk context --clear${NC} removes it."
  echo -e "\nExamples:"
  echo -e "  ${BLUE}tk list done${NC}"
  echo -e "  ${BLUE}tk list review --order-by-id${NC}"
  echo -e "  ${BLUE}tk list working --project tructa-adm${NC}"
}

# --- CONTEXT: project context files ---

# Helper: find the context file that applies to the current directory.
# The lookup walks up from $PWD and stops at ~/tasks or $HOME (inclusive).
find_context_file() {
  local dir="$PWD"
  local name

  while :; do
    for name in $TK_CONTEXT_FILES; do
      if [ -f "$dir/$name" ]; then
        echo "$dir/$name"
        return 0
      fi
    done
    [ "$dir" = "$TASKS_DIR" ] && return 1
    [ "$dir" = "$HOME" ] && return 1
    [ "$dir" = "/" ] && return 1
    dir=$(dirname "$dir")
  done
}

# Helper: project root that owns a given directory (walks up to ~/tasks)
project_from_path() {
  local dir="$1"
  local base

  while :; do
    base=$(basename "$dir")
    if [ -d "$dir/backlog" ] || [ -d "$dir/review" ] || [ -d "$dir/blocked" ] || [ -d "$dir/done" ]; then
      echo "$base"
      return 0
    fi
    if [ "$(dirname "$dir")" = "$TASKS_DIR" ]; then
      case "$base" in
        .* | 00_* | 99_* | reviews | review | done) ;;
        *) echo "$base"; return 0 ;;
      esac
    fi
    [ "$dir" = "/" ] && return 1
    [ "$dir" = "." ] && return 1
    dir=$(dirname "$dir")
  done
}

# Helper: project name stored in a context file.
# An explicit name inside the file wins; an empty file means "the project
# that owns the folder where the file lives".
context_project_from_file() {
  local ctx="$1"
  local name=""

  name=$(grep -v '^[[:space:]]*#' "$ctx" 2>/dev/null | grep -v '^[[:space:]]*$' | head -n 1 |
    sed -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//')

  if [ -n "$name" ]; then
    echo "$name"
    return 0
  fi

  project_from_path "$(dirname "$ctx")"
}

# Helper: resolve the active context -> "project<TAB>file"
resolve_context() {
  local ctx project
  ctx=$(find_context_file) || return 1
  project=$(context_project_from_file "$ctx") || return 1
  [ -n "$project" ] || return 1
  printf '%s\t%s\n' "$project" "$ctx"
}

# Helper: does a project exist under ~/tasks?
project_exists() {
  [ -n "$1" ] || return 1
  [ -d "$TASKS_DIR/$1" ]
}

# 1c. CONTEXT: show / create / remove the project context file
cmd_context() {
  local action="show"
  local project=""
  local target=""

  while [ $# -gt 0 ]; do
    case "$1" in
      --clear | --remove | --rm) action="clear"; shift ;;
      --show | --list) action="show"; shift ;;
      -h | --help)
        echo -e "${BLUE}tk context${NC}"
        echo -e "Usage: tk context [project] [--clear]"
        echo -e ""
        echo -e "  ${GREEN}tk context${NC}                 Show the context that applies to the current folder"
        echo -e "  ${GREEN}tk context {project}${NC}      Create a context file for {project} in the current folder"
        echo -e "  ${GREEN}tk context --clear${NC}        Remove the context file of the current folder"
        echo -e ""
        echo -e "Context files: ${YELLOW}$TK_CONTEXT_FILES${NC}"
        echo -e "The file may contain the project name, or be empty to use the folder it lives in."
        return 0
        ;;
      -*) echo -e "${RED}Error: unknown option '$1'${NC}"; return 1 ;;
      *)
        if [ "$action" = "show" ] && [ -z "$project" ]; then
          project="$1"
        else
          echo -e "${RED}Error: unexpected argument '$1'${NC}"
          return 1
        fi
        shift
        ;;
    esac
  done

  if [ "$action" = "clear" ]; then
    local removed=false name
    for name in $TK_CONTEXT_FILES; do
      if [ -f "$PWD/$name" ]; then
        rm -f "$PWD/$name"
        echo -e "${GREEN}✅ Removed context file: $PWD/$name${NC}"
        removed=true
      fi
    done
    if [ "$removed" = "false" ]; then
      echo -e "${YELLOW}⚠️ No context file in $PWD${NC}"
    fi
    return 0
  fi

  if [ -n "$project" ]; then
    if ! project_exists "$project"; then
      echo -e "${RED}Error: project '$project' not found in $TASKS_DIR${NC}"
      return 1
    fi
    target="$PWD/${TK_CONTEXT_FILES%% *}"
    printf '%s\n' "$project" >"$target"
    echo -e "${GREEN}✅ Context created: $target${NC}"
    echo -e "   ${BLUE}project:${NC} $project"
    echo -e "   ${BLUE}scope:${NC}  tk list now defaults to this project from $(pwd)"
    return 0
  fi

  # show
  local ctx ctx_project
  ctx=$(find_context_file)
  if [ -z "$ctx" ]; then
    echo -e "${YELLOW}📍 No context file found (searched up to $TASKS_DIR / $HOME)${NC}"
    echo -e "   ${BLUE}create one with:${NC} tk context {project}"
    return 0
  fi
  ctx_project=$(context_project_from_file "$ctx")
  echo -e "${MAGENTA}📍 CONTEXT${NC}"
  echo -e "  ${BLUE}file:${NC}    $ctx"
  echo -e "  ${BLUE}project:${NC} $ctx_project"
  if project_exists "$ctx_project"; then
    echo -e "  ${GREEN}✓ tk list is scoped to '$ctx_project' here${NC}"
  else
    echo -e "  ${RED}✗ project '$ctx_project' does not exist in $TASKS_DIR${NC}"
  fi
}

# 1b. LIST: show the tasks of a board
cmd_list() {
  local board="" order_by="id" project="" plain="false"
  local canonical="" ctx_file="" ctx_project=""

  while [ $# -gt 0 ]; do
    case "$1" in
      --order-by-id | --order-by | --id) order_by="id"; shift ;;
      --order-by-file | --order-by-name | --file | --name) order_by="file"; shift ;;
      --project | --proj)
        if [ $# -lt 2 ]; then
          echo -e "${RED}Error: --project requires a project name${NC}"
          return 1
        fi
        project="$2"
        shift 2
        ;;
      --plain | --raw | --no-color | --tsv) plain="true"; shift ;;
      -h | --help) show_list_help; return 0 ;;
      -*) echo -e "${RED}Error: unknown option '$1'${NC}"; show_list_help; return 1 ;;
      *)
        if [ -z "$board" ]; then
          board="$1"
        else
          echo -e "${RED}Error: unexpected argument '$1'${NC}"
          return 1
        fi
        shift
        ;;
    esac
  done

  # Context file: scopes the listing to a single project.
  # An explicit --project always wins over the context.
  if [ -z "$project" ]; then
    local ctx
    ctx=$(resolve_context) && {
      ctx_project=$(printf '%s' "$ctx" | cut -f1)
      ctx_file=$(printf '%s' "$ctx" | cut -f2)
      if ! project_exists "$ctx_project"; then
        echo -e "${YELLOW}⚠️ Context project '$ctx_project' not found in $TASKS_DIR (ignored)${NC}"
        ctx_project=""
        ctx_file=""
      fi
    }
    [ -n "$ctx_project" ] && project="$ctx_project"
  fi

  if [ -n "$project" ] && ! project_exists "$project"; then
    echo -e "${RED}Error: project '$project' not found in $TASKS_DIR${NC}"
    return 1
  fi

  # No board requested: keep the classic summary (backwards compatible)
  if [ -z "$board" ]; then
    if [ -n "$ctx_project" ]; then
      echo -e "${MAGENTA}📍 CONTEXT: ${ctx_project}${NC} ${BLUE}($(basename "$ctx_file"))${NC}"
    fi
    cmd_status --project "$project" --order-by "$order_by"
    return 0
  fi

  canonical=$(normalize_board "$board")
  if [ -z "$canonical" ]; then
    echo -e "${RED}Error: unknown board '$board'${NC}"
    echo -e "Valid boards: backlog review blocked done working all"
    return 1
  fi

  if [ -n "$ctx_project" ] && [ "$plain" != "true" ]; then
    echo -e "${MAGENTA}📍 CONTEXT: ${ctx_project}${NC} ${BLUE}($(basename "$ctx_file"))${NC}"
  fi

  local raw sorted
  raw=$(mktemp "${TMPDIR:-/tmp}/tk-list-raw.XXXXXX") || return 1
  sorted=$(mktemp "${TMPDIR:-/tmp}/tk-list-sorted.XXXXXX") || { rm -f "$raw"; return 1; }

  collect_board_tasks "$canonical" "$project" "$raw"

  if [ "$order_by" = "id" ]; then
    LC_ALL=C sort -t$'\t' -k1,1 -k2,2V -k7,7 "$raw" >"$sorted"
  else
    LC_ALL=C sort -t$'\t' -k3,3 -k7,7 "$raw" >"$sorted"
  fi

  local count
  count=$(wc -l <"$sorted" | tr -d ' ')

  if [ "$plain" = "true" ]; then
    awk -F'\t' '
      {
        id = ($2 == "" ? "-" : $2)
        printf "%s\t%s\t%s\t%s\t%s\n", id, $3, $4, $5, $6
      }
    ' "$sorted"
  else
    if [ "$count" = "1" ]; then
      echo -e "${BLUE}=== BOARD: ${canonical} (${count} task) ===${NC}"
    else
      echo -e "${BLUE}=== BOARD: ${canonical} (${count} tasks) ===${NC}"
    fi
    awk -F'\t' -v blue="$BLUE" -v yellow="$YELLOW" -v nc="$NC" '
      {
        n++
        ids[n] = ($2 == "" ? "-" : $2)
        proj[n] = $3
        stat[n] = $4
        title[n] = $6
        if (length(ids[n]) > wid) wid = length(ids[n])
        if (length(proj[n]) > wproj) wproj = length(proj[n])
      }
      END {
        if (n == 0) {
          print "  (no tasks)"
          exit
        }
        printf "%s%-*s  %-*s  %s%s\n", blue, wid, "ID", wproj, "PROJECT", "TASK", nc
        for (i = 1; i <= n; i++) {
          printf "  %-*s  %s%-*s%s  %s\n", wid, ids[i], yellow, wproj, proj[i], nc, title[i]
        }
      }
    ' "$sorted"
  fi

  rm -f "$raw" "$sorted"
}

# Helper: Locate task file by query non-interactively
find_task_file() {
  local query="$1"
  if [[ -z "$query" ]]; then
    return 1
  fi

  # Direct file path
  if [[ -f "$query" ]]; then
    echo "$query"
    return 0
  fi

  # Exact match by filename in $TASKS_DIR
  local exact=$(find "$TASKS_DIR" -not -path '*/.*' -name "$query" 2>/dev/null | head -n 1)
  if [[ -n "$exact" ]]; then
    echo "$exact"
    return 0
  fi

  # Match filename containing query (case insensitive)
  local match=$(find "$TASKS_DIR" -not -path '*/.*' -iname "*$query*.md" 2>/dev/null | head -n 1)
  if [[ -n "$match" ]]; then
    echo "$match"
    return 0
  fi

  # Match by ticket ID stored inside the file (the ID is not part of the
  # file name anymore, e.g. "**ID:** PROJ-123" or "# Task: [PROJ-123] ...")
  local by_id=$(find "$TASKS_DIR" -name "*.md" -not -path '*/.*' \
    -exec grep -l -F "**ID:** $query" {} + 2>/dev/null | head -n 1)
  if [[ -z "$by_id" ]]; then
    by_id=$(find "$TASKS_DIR" -name "*.md" -not -path '*/.*' \
      -exec grep -l -F "[$query]" {} + 2>/dev/null | head -n 1)
  fi
  if [[ -n "$by_id" ]]; then
    echo "$by_id"
    return 0
  fi

  return 1
}

# Helper: Interactive task selector displaying relative paths (Project/status/filename.md)
select_task_file_with_fzf() {
  local prompt="$1"
  local with_preview="$2"

  local rel_file=""
  if [[ "$with_preview" == "true" ]]; then
    rel_file=$(
      cd "$TASKS_DIR" || return
      find . -mindepth 2 -not -path '*/.*' -not -path './00_WORKING/*' -not -path './99_ARCHIVE/*' -name "*.md" 2>/dev/null | \
        sed 's|^\./||' | \
        fzf --prompt "$prompt" --preview 'bat --color=always "$TASKS_DIR/{}" 2>/dev/null || cat "$TASKS_DIR/{}"' --height 60% --reverse
    )
  else
    rel_file=$(
      cd "$TASKS_DIR" || return
      find . -mindepth 2 -not -path '*/.*' -not -path './00_WORKING/*' -not -path './99_ARCHIVE/*' -name "*.md" 2>/dev/null | \
        sed 's|^\./||' | \
        fzf --prompt "$prompt" --height 40% --reverse
    )
  fi

  if [[ -n "$rel_file" ]]; then
    echo "$TASKS_DIR/$rel_file"
  fi
}

# --- TASK FILES: helpers ---

# Helper: extract the ticket ID out of a slug.
# The ID is the leading UPPERCASE prefix followed by the first numeric
# segment:  TRUCTA-ADM-25-biometry-validator  ->  TRUCTA-ADM-25
extract_task_id() {
  printf '%s' "$1" | awk -F'-' '
    {
      id = ""
      found = 0
      for (i = 1; i <= NF; i++) {
        if (i == 1) {
          if ($i !~ /^[A-Z][A-Z0-9]*$/) { print ""; exit }
          id = $i
          continue
        }
        if ($i ~ /^[0-9]+$/) { id = id "-" $i; found = 1; break }
        id = id "-" $i
      }
      if (found) print id
      else print ""
    }
  '
}

# Helper: create a task file from the template filling id / project / created
create_task_file() {
  local dest="$1" project="$2" title="$3" id="$4"
  local header="$title"

  cp "$TEMPLATE" "$dest"

  if [ -n "$id" ] && [ -n "$title" ]; then
    header="[$id] $title"
  elif [ -n "$id" ]; then
    header="[$id]"
  fi

  awk -v header="$header" -v id="$id" -v project="$project" -v created="$(date +%Y-%m-%d)" '
    BEGIN { t = 0; i = 0; s = 0; c = 0; p = 0 }
    /^#[[:space:]]*Task:/ && !t {
      print "# Task: " header
      t = 1
      next
    }
    /^-[[:space:]]+\*\*Status:\*\*/ && !i && id != "" { print "- **ID:** " id; i = 1 }
    /^-[[:space:]]+\*\*Status:\*\*/ && !s { print "- **Status:** #backlog"; s = 1; next }
    /^-[[:space:]]+\*\*Created:\*\*/ && !c { print "- **Created:** " created; c = 1; next }
    /^-[[:space:]]+\*\*Project:\*\*/ && !p { print "- **Project:** " project; p = 1; next }
    { print }
  ' "$dest" >"$dest.tmp" && mv "$dest.tmp" "$dest"
}

# 2. NEW: Create task from template
cmd_new() {
  local project="$1"
  local slug="$2"
  local title="$3"

  # Non-interactive mode (when project and slug are provided)
  if [[ -n "$project" && -n "$slug" ]]; then
    local project_dir="$TASKS_DIR/$project"
    if [[ ! -d "$project_dir" ]]; then
      mkdir -p "$project_dir/backlog" "$project_dir/review" "$project_dir/blocked" "$project_dir/done"
    fi

    local task_id filename dest
    task_id=$(extract_task_id "$slug")

    filename="$(date +%Y%m%d)-$slug.md"
    dest="$project_dir/backlog/$filename"
    local n=2
    while [ -e "$dest" ]; do
      filename="$(date +%Y%m%d)-$slug-$n.md"
      dest="$project_dir/backlog/$filename"
      n=$((n + 1))
    done

    create_task_file "$dest" "$project" "$title" "$task_id"
    echo -e "${GREEN}✅ Task created:${NC} $dest"
    [ -n "$task_id" ] && echo -e "   ${BLUE}ID:${NC} $task_id"
    return 0
  fi

  # Interactive fallback using fzf (relative directory selection)
  local rel_project=$(
    cd "$TASKS_DIR" || return
    find . -maxdepth 1 -mindepth 1 -type d -not -path "*/.*" -not -path "./00_WORKING" -not -path "./99_ARCHIVE" -not -path "./reviews" 2>/dev/null | \
      sed 's|^\./||' | \
      fzf --prompt "Select Project: "
  )
  [[ -z "$rel_project" ]] && return
  local project_sel="$TASKS_DIR/$rel_project"

  echo -n "Task title (slug): "
  read slug
  local task_id filename dest
  task_id=$(extract_task_id "$slug")
  filename="$(date +%Y%m%d)-$slug.md"
  dest="$project_sel/backlog/$filename"
  local n=2
  while [ -e "$dest" ]; do
    filename="$(date +%Y%m%d)-$slug-$n.md"
    dest="$project_sel/backlog/$filename"
    n=$((n + 1))
  done

  create_task_file "$dest" "$rel_project" "" "$task_id"
  if [ -t 0 ] && command -v nvim &>/dev/null; then
    nvim "$dest"
  else
    echo -e "${GREEN}✅ Task created:${NC} $dest"
  fi
}

# 3. WORK: Link to 00_WORKING
cmd_work() {
  local query="$1"
  local file=""

  if [[ -n "$query" ]]; then
    file=$(find_task_file "$query")
    if [[ -z "$file" ]]; then
      echo -e "${RED}Error: Task matching '$query' not found in $TASKS_DIR${NC}"
      return 1
    fi
  else
    file=$(select_task_file_with_fzf "Activate task: ")
  fi

  if [[ -n "$file" ]]; then
    mkdir -p "$WORKING_DIR"
    ln -sf "$file" "$WORKING_DIR/$(basename "$file")"
    echo -e "${GREEN}🚀 Task linked to 00_WORKING:${NC} $(basename "$file")"
  fi
}

# 4. OPEN: Search and open/print any task
cmd_open() {
  local query="$1"
  local file=""

  if [[ -n "$query" ]]; then
    file=$(find_task_file "$query")
    if [[ -z "$file" ]]; then
      echo -e "${RED}Error: Task matching '$query' not found in $TASKS_DIR${NC}"
      return 1
    fi
  else
    file=$(select_task_file_with_fzf "Open task: " "true")
  fi

  if [[ -n "$file" ]]; then
    if [ -t 0 ] && command -v nvim &>/dev/null; then
      nvim "$file"
    else
      echo -e "${BLUE}📄 Task file (${file}):${NC}"
      cat "$file"
    fi
  fi
}

# Helper: Move task to a new status
cmd_move() {
  local target_status="$1"
  local query="$2"
  local file=""

  if [[ -n "$query" ]]; then
    file=$(find_task_file "$query")
    if [[ -z "$file" ]]; then
      echo -e "${RED}Error: Task matching '$query' not found in $TASKS_DIR${NC}"
      return 1
    fi
  else
    file=$(select_task_file_with_fzf "Move to $target_status: ")
  fi

  if [[ -n "$file" ]]; then
    local filename=$(basename "$file")
    local project_dir=$(dirname $(dirname "$file"))
    local dest="$project_dir/$target_status/$filename"

    mkdir -p "$project_dir/$target_status"
    mv "$file" "$dest"

    # Cleanup symlink in 00_WORKING if it exists
    find "$WORKING_DIR" -lname "$file" -delete 2>/dev/null
    find "$WORKING_DIR" -name "$filename" -delete 2>/dev/null

    echo -e "${GREEN}✅ Task moved to $target_status:${NC} $dest"
  fi
}

# 5. REVIEW: Move task to review or initialize a diffc review file
cmd_review_init() {
  local ticket_id="$1"
  local change1="$2"
  local change2="$3"

  if [[ -z "$ticket_id" ]]; then
    echo -e "${RED}Usage: tk review init <ticket-id> [change1] [change2]${NC}"
    return 1
  fi

  # Default change2 to main/master if not provided
  if [[ -z "$change2" ]]; then
    if git rev-parse --verify main >/dev/null 2>&1 || (command -v jj >/dev/null 2>&1 && jj bookmark list 2>/dev/null | grep -q '\bmain\b'); then
      change2="main"
    elif git rev-parse --verify master >/dev/null 2>&1 || (command -v jj >/dev/null 2>&1 && jj bookmark list 2>/dev/null | grep -q '\bmaster\b'); then
      change2="master"
    else
      change2="main"
    fi
  fi

  # Default change1: target branch matching ticket_id, current branch, or ticket_id
  if [[ -z "$change1" ]]; then
    if git rev-parse --verify "$ticket_id" >/dev/null 2>&1 || (command -v jj >/dev/null 2>&1 && jj bookmark list 2>/dev/null | grep -q "\b$ticket_id\b"); then
      change1="$ticket_id"
    else
      local curr_branch=""
      if git rev-parse --is-inside-work-tree >/dev/null 2>&1; then
        curr_branch=$(git symbolic-ref --short HEAD 2>/dev/null)
      elif command -v jj >/dev/null 2>&1 && jj root >/dev/null 2>&1; then
        curr_branch=$(jj bookmark list 2>/dev/null | grep '\*' | awk '{print $1}')
      fi
      if [[ -n "$curr_branch" && "$curr_branch" != "$change2" ]]; then
        change1="$curr_branch"
      else
        change1="$ticket_id"
      fi
    fi
  fi

  local target_dir="$TASKS_DIR/reviews/$ticket_id"
  mkdir -p "$target_dir"

  local safe_c1=$(echo "$change1" | tr '/' '-')
  local safe_c2=$(echo "$change2" | tr '/' '-')
  local filename="${safe_c1}_${safe_c2}.diffc"
  local dest_path="$target_dir/$filename"

  echo -e "${BLUE}🔍 Generating diff for ticket ${ticket_id} (${change1} vs ${change2})...${NC}"

  local python_bin="python3"
  local diffcomm_script="$SCRIPT_DIR/diffcomm.py"

  if [[ ! -f "$diffcomm_script" ]]; then
    echo -e "${RED}Error: diffcomm.py not found in $SCRIPT_DIR${NC}"
    return 1
  fi

  local diff_output=""
  local diff_status=0

  if command -v jj >/dev/null 2>&1 && jj root >/dev/null 2>&1; then
    diff_output=$(jj diff --from "$change2" --to "$change1" 2>&1)
    diff_status=$?
  elif git rev-parse --is-inside-work-tree >/dev/null 2>&1; then
    diff_output=$(git diff "$change2".."$change1" 2>&1)
    diff_status=$?
  else
    echo -e "${RED}Error: Not inside a Jujutsu (jj) or Git repository.${NC}"
    return 1
  fi

  if [[ $diff_status -ne 0 ]]; then
    echo -e "${RED}❌ Diff command failed (${change2} vs ${change1}):${NC}"
    echo "$diff_output"
    return 1
  fi

  echo "$diff_output" | "$python_bin" "$diffcomm_script" init "$dest_path"

  if [[ $? -eq 0 && -f "$dest_path" ]]; then
    echo -e "${GREEN}✅ Generated annotated diffc file:${NC} $dest_path"
  else
    echo -e "${RED}❌ Failed to generate diffc file.${NC}"
    return 1
  fi
}

resolve_diffc_file() {
  local target="$1"

  # Direct file match
  if [[ -n "$target" && -f "$target" ]]; then
    echo "$target"
    return 0
  fi

  # Directory match under ~/tasks/reviews/<target>
  if [[ -n "$target" && -d "$TASKS_DIR/reviews/$target" ]]; then
    local count=$(find "$TASKS_DIR/reviews/$target" -name "*.diffc" 2>/dev/null | wc -l)
    if [[ "$count" -eq 1 ]]; then
      find "$TASKS_DIR/reviews/$target" -name "*.diffc"
      return 0
    elif [[ "$count" -gt 1 ]]; then
      if command -v fzf &>/dev/null; then
        find "$TASKS_DIR/reviews/$target" -name "*.diffc" | fzf --prompt "Select review for $target: " --height 40% --reverse
        return 0
      else
        find "$TASKS_DIR/reviews/$target" -name "*.diffc" | head -n 1
        return 0
      fi
    fi
  fi

  # Interactive search across all review .diffc files
  if command -v fzf &>/dev/null; then
    find "$TASKS_DIR/reviews" -name "*.diffc" 2>/dev/null | fzf --prompt "Select review .diffc file: " --height 40% --reverse
  fi
}

cmd_review() {
  local subcmd="$1"

  case "$subcmd" in
  init)
    shift
    cmd_review_init "$@"
    ;;
  comment | reply | list | show | strip | validate)
    shift
    local target="$1"
    local diffc_file=""

    if [[ -n "$target" && ( "$target" == *.diffc || -d "$TASKS_DIR/reviews/$target" || -f "$target" ) ]]; then
      diffc_file=$(resolve_diffc_file "$target")
      shift
    else
      diffc_file=$(resolve_diffc_file "")
    fi

    if [[ -z "$diffc_file" || ! -f "$diffc_file" ]]; then
      echo -e "${RED}Error: No valid .diffc file specified or selected.${NC}"
      return 1
    fi

    python3 "$SCRIPT_DIR/diffcomm.py" "$subcmd" "$diffc_file" "$@"
    ;;
  diffcomm)
    shift
    python3 "$SCRIPT_DIR/diffcomm.py" "$@"
    ;;
  "")
    cmd_move "review"
    ;;
  *)
    # If subcmd is not a recognized diffcomm subcommand, treat as task movement
    cmd_move "review" "$subcmd"
    ;;
  esac
}

# 6. DONE: Move task to done
cmd_done() {
  cmd_move "done" "$1"
}

# 6b. BLOCKED: Move task to blocked
cmd_blocked() {
  cmd_move "blocked" "$1"
}

# 6c. BACKLOG: Move task to backlog
cmd_backlog() {
  cmd_move "backlog" "$1"
}

# 6d. ARCHIVE: Move completed task to 99_ARCHIVE
cmd_archive() {
  local query="$1"
  local file=""

  if [[ -n "$query" ]]; then
    file=$(find_task_file "$query")
    if [[ -z "$file" ]]; then
      echo -e "${RED}Error: Task matching '$query' not found in $TASKS_DIR${NC}"
      return 1
    fi
  else
    # Interactive selection prioritizing done/ tasks
    local rel_file=$(
      cd "$TASKS_DIR" || return
      find . -mindepth 2 -path '*/done/*' -not -path '*/.*' -name "*.md" 2>/dev/null | \
        sed 's|^\./||' | \
        fzf --prompt "Archive done task: " --height 40% --reverse
    )
    if [[ -n "$rel_file" ]]; then
      file="$TASKS_DIR/$rel_file"
    else
      file=$(select_task_file_with_fzf "Archive task: ")
    fi
  fi

  if [[ -n "$file" && -f "$file" ]]; then
    local filename=$(basename "$file")
    local project_name=$(basename $(dirname $(dirname "$file")))

    local archive_dir="$TASKS_DIR/99_ARCHIVE"
    if [[ "$project_name" != "tasks" && "$project_name" != "." && -n "$project_name" ]]; then
      archive_dir="$TASKS_DIR/99_ARCHIVE/$project_name"
    fi
    mkdir -p "$archive_dir"
    local dest="$archive_dir/$filename"

    mv "$file" "$dest"

    # Cleanup symlinks in 00_WORKING
    find "$WORKING_DIR" -lname "$file" -delete 2>/dev/null
    find "$WORKING_DIR" -name "$filename" -delete 2>/dev/null

    echo -e "${GREEN}📦 Task archived to:${NC} $dest"
  fi
}

# 7. INIT: Initialize structure and symbolic link
cmd_init() {
  local bin_dir="$HOME/bin"
  local tk_bin="$bin_dir/tk"

  if [[ -f "$tk_bin" && -d "$TASKS_DIR" ]]; then
    echo -e "${YELLOW}⚠️ tk already seems to be initialized.${NC}"
    echo "If you want to reinstall, delete $tk_bin and $TASKS_DIR"
    return 0
  fi

  echo -e "${BLUE}🔧 Initializing tk...${NC}"

  # Basic directories
  mkdir -p "$TASKS_DIR/.templates"
  mkdir -p "$TASKS_DIR/00_WORKING"
  mkdir -p "$TASKS_DIR/99_ARCHIVE"
  mkdir -p "$TASKS_DIR/reviews"
  echo "📂 Folder structure created in $TASKS_DIR"

  # Source paths (SCRIPT_DIR was resolved at script start)
  local source_path="$SCRIPT_DIR/$(basename "$0")"
  local template_source="$SCRIPT_DIR/task_template.md"

  # Copy template from repository if it exists
  if [ -f "$template_source" ]; then
    cp "$template_source" "$TEMPLATE"
    echo "📄 Template copied from $template_source"
  else
    # Fallback: create basic template if file is not found
    cat <<EOF >"$TEMPLATE"
# Task: 

- **Status:** #backlog
- **Created: $(date +%Y-%m-%d)**

## Description
(Quick context)

## TODO
- [ ] 
EOF
    echo "📄 Basic template created (could not find $template_source)"
  fi

  # Create symbolic link in ~/bin/tk
  mkdir -p "$bin_dir"
  ln -sf "$source_path" "$tk_bin"
  echo "🔗 Symbolic link created in $tk_bin"

  echo -e "\n${GREEN}✅ Ready!${NC} Make sure $bin_dir is in your PATH."
}

# 8. PUSH: Push project to remote via rsync
cmd_push() {
  local project_name="$1"
  local remote_input="$2"

  if [[ -z "$project_name" || -z "$remote_input" ]]; then
    echo -e "${RED}Usage: tk push {project_name} {user@host[:path]}${NC}"
    return 1
  fi

  local project_path="$TASKS_DIR/$project_name"

  if [[ ! -d "$project_path" ]]; then
    echo -e "${RED}❌ Project '$project_name' does not exist in $TASKS_DIR${NC}"
    return 1
  fi

  # Normalize remote URL and handle trailing slash
  local remote_url="$remote_input"
  if [[ "$remote_input" != *:* ]]; then
    remote_url="$remote_input:tasks/$project_name"
  fi
  # Ensure remote_url ends with a slash for rsync content sync
  remote_url="${remote_url%/}/"

  echo -e "${BLUE}📤 Pushing '$project_name' -> $remote_url...${NC}"
  rsync -avz --progress "$project_path/" "$remote_url"
}

# 9. PULL: Pull project from remote via rsync
cmd_pull() {
  local project_name="$1"
  local remote_input="$2"

  if [[ -z "$project_name" || -z "$remote_input" ]]; then
    echo -e "${RED}Usage: tk pull {project_name} {user@host[:path]}${NC}"
    return 1
  fi

  local project_path="$TASKS_DIR/$project_name"

  # Create local project directory if it doesn't exist
  if [[ ! -d "$project_path" ]]; then
    echo -e "${YELLOW}📁 Local project folder not found. Creating $project_path...${NC}"
    mkdir -p "$project_path"
  fi

  # Normalize remote URL and handle trailing slash
  local remote_url="$remote_input"
  if [[ "$remote_input" != *:* ]]; then
    remote_url="$remote_input:tasks/$project_name"
  fi
  # Ensure remote_url ends with a slash for rsync content sync
  remote_url="${remote_url%/}/"

  echo -e "${BLUE}📥 Pulling '$project_name' <- $remote_url...${NC}"
  rsync -avz --progress "$remote_url" "$project_path/"
}

# 10. PROJ: Create project structure
cmd_proj() {
  local project_name="$1"

  if [[ -z "$project_name" ]]; then
    echo -n "New project name: "
    read project_name
  fi

  local project_path="$TASKS_DIR/$project_name"

  if [[ -d "$project_path" ]]; then
    echo -e "${YELLOW}⚠️ Project '$project_name' already exists.${NC}"
    return 1
  fi

  echo -e "${BLUE}📁 Creating project: $project_name...${NC}"
  mkdir -p "$project_path/backlog"
  mkdir -p "$project_path/review"
  mkdir -p "$project_path/blocked"
  mkdir -p "$project_path/done"

  echo -e "${GREEN}✅ Project created in $project_path${NC}"
}

# 11. BOARD: Render ~/tasks as a Trello-like board (HTML)
cmd_board() {
  local mode="build"
  local project=""
  local out=""
  local port="8765"
  local open_browser=false
  local serve_mode=false

  while [[ $# -gt 0 ]]; do
    case "$1" in
      serve|--serve) serve_mode=true; shift ;;
      build|--build) serve_mode=false; shift ;;
      --project|-p) project="$2"; shift 2 ;;
      --out|-o) out="$2"; shift 2 ;;
      --port) port="$2"; shift 2 ;;
      --open) open_browser=true; shift ;;
      --no-open) open_browser=false; shift ;;
      -h|--help)
        echo -e "${BLUE}tk board${NC}"
        echo -e "Usage: tk board [project] [--serve] [--open] [--out FILE] [--port N]"
        echo -e ""
        echo -e "  ${GREEN}tk board${NC}                     Build the board (default: ~/.tk/board/index.html)"
        echo -e "  ${GREEN}tk board serve${NC}              Serve the board live (drag & drop moves the files)"
        echo -e "  ${GREEN}tk board tructa-adm${NC}        Build the board for a single project"
        echo -e "  ${GREEN}tk board --open${NC}            Build and open it in the browser"
        return 0
        ;;
      -*) echo -e "${RED}Unknown option: $1${NC}"; return 1 ;;
      *) project="$1"; shift ;;
    esac
  done

  local board_script="$SCRIPT_DIR/board.py"
  if [[ ! -f "$board_script" ]]; then
    echo -e "${RED}Error: board.py not found in $SCRIPT_DIR${NC}"
    return 1
  fi

  if [[ ! -d "$TASKS_DIR" ]]; then
    echo -e "${RED}Error: tasks directory not found: $TASKS_DIR${NC}"
    return 1
  fi

  local python_bin="python3"
  local args=("$board_script")

  if [[ "$serve_mode" == "true" ]]; then
    args+=("serve" "--port" "$port")
    [[ -n "$project" ]] && args+=("--project" "$project")
    [[ "$open_browser" == "true" ]] && args+=("--open")
    exec "$python_bin" "${args[@]}"
  else
    mode="build"
    args+=("build")
    [[ -n "$out" ]] && args+=("--out" "$out")
    [[ -n "$project" ]] && args+=("--project" "$project")
    [[ "$open_browser" == "true" ]] && args+=("--open")
    "$python_bin" "${args[@]}"
  fi
}

# --- HELP FUNCTIONS ---

show_help() {
  echo -e "${BLUE}tk - Minimalist Task Manager${NC}"
  echo -e "Usage: tk {command|--flag} [args]\n"
  echo -e "Interactive & Non-Interactive Commands:"
  echo -e "  ${GREEN}init | --init${NC}                            Initialize folder structure and link tk to ~/bin"
  echo -e "  ${GREEN}proj | --proj {name}${NC}                     Create a new project structure"
  echo -e "  ${GREEN}status | --status${NC}                        Show current focus and active projects summary"
  echo -e "  ${GREEN}list | ls [board]${NC}                        List the tasks of a board (backlog|review|blocked|done|working|all)"
  echo -e "  ${GREEN}list [board] --order-by-id${NC}               List a board ordered by ticket ID (default)"
  echo -e "  ${GREEN}list [board] --order-by-file${NC}             List a board ordered by filename (creation date)"
  echo -e "  ${GREEN}list [board] --project {name}${NC}            List a board for a single project"
  echo -e "  ${GREEN}list [board] --plain${NC}                     List a board as machine readable TSV (no colors)"
  echo -e "  ${GREEN}context | ctx [project]${NC}                  Show/create the project context file (.tk-context)"
  echo -e "  ${GREEN}new | --new {proj} {slug} [title]${NC}        Create task (non-interactive if args provided)"
  echo -e "  ${GREEN}work | --work {task-query}${NC}               Link task to 00_WORKING (non-interactive if arg provided)"
  echo -e "  ${GREEN}review | --review {task-query}${NC}           Move task to 'review' folder"
  echo -e "  ${GREEN}done | --done {task-query}${NC}               Move task to 'done' folder"
  echo -e "  ${GREEN}archive | --archive {task-query}${NC}        Move completed task to 99_ARCHIVE"
  echo -e "  ${GREEN}blocked | --blocked {task-query}${NC}         Move task to 'blocked' folder"
  echo -e "  ${GREEN}backlog | --backlog {task-query}${NC}         Move task to 'backlog' folder"
  echo -e "  ${GREEN}open | --open {task-query}${NC}               Open or view task contents"
  echo -e "\nBoard Commands:"
  echo -e "  ${GREEN}board | --board {project}${NC}                 Build a Trello-like board of all projects (HTML)"
  echo -e "  ${GREEN}board serve${NC}                              Serve the board live (drag & drop moves the files)"
  echo -e "  ${GREEN}board {project} --open${NC}                  Build the board for one project and open it"
  echo -e "\nDiff Review Commands (via diffcomm):"
  echo -e "  ${GREEN}review init <id> [c1] [c2]${NC}               Generate .diffc review file for ticket"
  echo -e "  ${GREEN}review show <id|file>${NC}                    Display colorized diff and inline comments"
  echo -e "  ${GREEN}review comment <id|file> [args]${NC}          Add inline comment to target file & line"
  echo -e "  ${GREEN}review reply <id|file> [args]${NC}            Add threaded reply to an existing comment"
  echo -e "  ${GREEN}review list <id|file>${NC}                    List all inline comments in tabular view"
  echo -e "  ${GREEN}review strip <id|file> [-o file]${NC}         Export clean patch without comments"
  echo -e "  ${GREEN}review validate <id|file>${NC}              Validate hunk header line counts & syntax"
  echo -e "\nRemote Sync Commands:"
  echo -e "  ${GREEN}push | --push {proj} {host}${NC}              Push project folder to remote (~/tasks/)"
  echo -e "  ${GREEN}pull | --pull {proj} {host}${NC}              Pull project folder from remote (~/tasks/)"
  echo -e "\nHelp Options:"
  echo -e "  ${YELLOW}--help | -h${NC}                              Show this help message"
  echo -e "  ${YELLOW}--help-ai-jira-sync${NC}                     Show guide for AI-driven Jira task syncing"
}

show_jira_help() {
  local jira_guide="$SCRIPT_DIR/jira-acli-task-creation.md"

  if [ -f "$jira_guide" ]; then
    if command -v bat &>/dev/null; then
      bat --style=plain --paging=never "$jira_guide"
    else
      cat "$jira_guide"
    fi
  else
    echo -e "${RED}Error: jira-acli-task-creation.md not found in $SCRIPT_DIR${NC}"
  fi
}

# --- MAIN LOGIC ---

case "$1" in
status | --status)
  shift
  cmd_status "$@"
  ;;
list | ls | --list | --ls)
  shift
  cmd_list "$@"
  ;;
context | ctx | --context)
  shift
  cmd_context "$@"
  ;;
new | --new) cmd_new "$2" "$3" "$4" ;;
work | current | cur | --work | --cur | --current) cmd_work "$2" ;;
open | --open) cmd_open "$2" ;;
review | --review) cmd_review "${@:2}" ;;
done | --done) cmd_done "$2" ;;
archive | --archive) cmd_archive "$2" ;;
blocked | --blocked) cmd_blocked "$2" ;;
backlog | --backlog) cmd_backlog "$2" ;;
init | --init) cmd_init ;;
push | --push) cmd_push "$2" "$3" ;;
pull | --pull) cmd_pull "$2" "$3" ;;
project | proj | --proj | --project) cmd_proj "$2" ;;
board | --board)
  shift
  cmd_board "$@"
  ;;
--help | -h) show_help ;;
--help-ai-jira-sync) show_jira_help ;;
*)
  show_help
  exit 1
  ;;
esac
