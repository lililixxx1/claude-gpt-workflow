#!/usr/bin/env bash
set -euo pipefail

usage() {
  cat <<'USAGE'
Usage:
  ask_codex.sh <task> [options]
  ask_codex.sh -t <task> [options]
  ask_codex.sh --parallel <file> --task-id <id> [options]

Task input:
  <task>                       First positional argument is the task text
  -t, --task <text>            Alias for positional task (backward compat)
  (stdin)                      Pipe task text via stdin if no arg/flag given

File context (optional, repeatable):
  -f, --file <path>            Priority file path

Multi-turn:
      --session <id>           Resume a previous session (thread_id from prior run)

Options:
  -w, --workspace <path>       Workspace directory (default: current directory)
      --parallel <file>        Execute a parallel task definition file
      --model <name>           Model override
      --reasoning <level>      Reasoning effort: low, medium, high (default: medium)
      --sandbox <mode>         Sandbox mode override
      --read-only              Read-only sandbox (no file changes)
      --full-auto              Full-auto mode (default)
      --timeout <seconds>      Maximum Codex runtime (default: 7200)
      --retry <count>          Retry count for retryable failures (default: 0)
      --role <role>            Role: builder, reviewer, researcher, planner
      --task-id <id>           Write task state to .cgpt/tasks/<id>/task.json
  -o, --output <path>          Output file path
  -h, --help                   Show this help

Output (on success):
  session_id=<thread_id>       Use with --session for follow-up calls
  output_path=<file>           Path to response markdown

Examples:
  # New task (positional)
  ask_codex.sh "Add error handling to api.ts" -f src/api.ts

  # With explicit workspace
  ask_codex.sh "Fix the bug" -w /other/repo

  # Continue conversation
  ask_codex.sh "Also add retry logic" --session <id>

  # Execute parallel subtasks
  ask_codex.sh --parallel tasks.parallel --task-id auth-work
USAGE
}

require_cmd() {
  if ! command -v "$1" >/dev/null 2>&1; then
    echo "[ERROR] Missing required command: $1" >&2
    exit 1
  fi
}

trim_whitespace() {
  awk 'BEGIN { RS=""; ORS="" } { gsub(/^[ \t\r\n]+|[ \t\r\n]+$/, ""); print }' <<<"$1"
}

to_abs_if_exists() {
  local target="$1"
  if [[ -e "$target" ]]; then
    local dir
    dir="$(cd "$(dirname "$target")" && pwd)"
    echo "$dir/$(basename "$target")"
    return
  fi
  echo "$target"
}

resolve_file_ref() {
  local workspace="$1" raw="$2" cleaned
  cleaned="$(trim_whitespace "$raw")"
  [[ -z "$cleaned" ]] && { echo ""; return; }
  if [[ "$cleaned" =~ ^(.+)#L[0-9]+$ ]]; then cleaned="${BASH_REMATCH[1]}"; fi
  if [[ "$cleaned" =~ ^(.+):[0-9]+(-[0-9]+)?$ ]]; then cleaned="${BASH_REMATCH[1]}"; fi
  if [[ "$cleaned" != /* ]]; then cleaned="$workspace/$cleaned"; fi
  to_abs_if_exists "$cleaned"
}

append_file_refs() {
  local raw="$1" item
  IFS=',' read -r -a items <<< "$raw"
  for item in "${items[@]}"; do
    local trimmed
    trimmed="$(trim_whitespace "$item")"
    [[ -n "$trimmed" ]] && file_refs+=("$trimmed")
  done
}

is_nonnegative_integer() {
  [[ "$1" =~ ^[0-9]+$ ]]
}

is_positive_integer() {
  [[ "$1" =~ ^[1-9][0-9]*$ ]]
}

is_valid_task_id() {
  [[ "$1" =~ ^[A-Za-z0-9][A-Za-z0-9._-]*$ ]]
}

role_template() {
  local skill_dir role_file
  skill_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
  role_file="$skill_dir/roles/$1.md"
  if [[ -f "$role_file" ]]; then
    cat "$role_file"
    return 0
  fi

  case "$1" in
    builder)
      echo "You are a code implementation agent. Your job is to write code according to the given plan. Follow existing code conventions. Keep changes minimal and focused. After implementation, list all changed files and summarize each change."
      ;;
    reviewer)
      echo "You are a critical code reviewer. Analyze the provided code/plan for: correctness, security, performance, error handling, naming clarity, and adherence to project conventions. Rate each issue as Critical/High/Medium/Low. Be thorough and specific — cite exact file paths and line references."
      ;;
    researcher)
      echo "You are a technical researcher. Investigate the given topic thoroughly. Read relevant source files, analyze patterns, and produce a structured report with: findings, code references, trade-offs, and actionable recommendations. Do NOT modify any files."
      ;;
    planner)
      echo "You are a technical planner. Given the requirements, produce a detailed implementation plan with: affected files (ordered by dependency), implementation steps, risk assessment, and testing strategy. The plan must be concrete enough for another agent to execute without ambiguity."
      ;;
    *)
      return 1
      ;;
  esac
}

parallel_task_path() {
  local base_dir="$1" task="$2" name="$3"
  printf '%s/%s/%s' "$base_dir" "$task" "$name"
}

parallel_files_count() {
  local raw="$1" count=0 item trimmed
  IFS=',' read -r -a items <<< "$raw"
  for item in "${items[@]}"; do
    trimmed="$(trim_whitespace "$item")"
    [[ -n "$trimmed" ]] && count=$((count + 1))
  done
  echo "$count"
}

parallel_deps_satisfied() {
  local deps="$1" completed_file="$2" dep trimmed
  [[ -z "$(trim_whitespace "$deps")" ]] && return 0
  IFS=',' read -r -a dep_items <<< "$deps"
  for dep in "${dep_items[@]}"; do
    trimmed="$(trim_whitespace "$dep")"
    [[ -z "$trimmed" ]] && continue
    grep -Fxq "$trimmed" "$completed_file" || return 1
  done
  return 0
}

parallel_deps_failed() {
  local deps="$1" failed_file="$2" dep trimmed
  [[ -z "$(trim_whitespace "$deps")" ]] && return 1
  IFS=',' read -r -a dep_items <<< "$deps"
  for dep in "${dep_items[@]}"; do
    trimmed="$(trim_whitespace "$dep")"
    [[ -z "$trimmed" ]] && continue
    grep -Fxq "$trimmed" "$failed_file" && return 0
  done
  return 1
}

parallel_finalize_task() {
  local spec_dir="$1" order_file="$2" current_content="$3"
  local current_id="$4" current_files="$5" current_dependencies="$6"
  local task_dir

  current_id="$(trim_whitespace "$current_id")"
  current_files="$(trim_whitespace "$current_files")"
  current_dependencies="$(trim_whitespace "$current_dependencies")"

  [[ -z "$current_id" ]] && { echo "[ERROR] Parallel task is missing id." >&2; return 1; }
  [[ "$current_id" =~ ^[A-Za-z0-9._-]+$ ]] || { echo "[ERROR] Invalid parallel task id: $current_id" >&2; return 1; }
  [[ -n "$current_files" ]] || { echo "[ERROR] Parallel task '$current_id' is missing files." >&2; return 1; }

  task_dir="$(parallel_task_path "$spec_dir" "$current_id" "")"
  task_dir="${task_dir%/}"
  if [[ -e "$task_dir" ]]; then
    echo "[ERROR] Duplicate parallel task id: $current_id" >&2
    return 1
  fi

  mkdir -p "$task_dir"
  printf '%s\n' "$current_id" > "$task_dir/id"
  printf '%s\n' "$current_files" > "$task_dir/files"
  printf '%s\n' "$current_dependencies" > "$task_dir/dependencies"
  mv "$current_content" "$task_dir/content"
  printf '%s\n' "$current_id" >> "$order_file"
}

parse_parallel_file() {
  local source_file="$1" spec_dir="$2"
  local order_file="$spec_dir/tasks.list"
  local line mode current_id current_files current_dependencies current_content seen_task
  local dep dep_line trimmed id

  [[ -f "$source_file" ]] || { echo "[ERROR] Parallel file does not exist: $source_file" >&2; return 1; }

  mkdir -p "$spec_dir"
  : > "$order_file"
  mode="idle"
  current_id=""
  current_files=""
  current_dependencies=""
  current_content=""
  seen_task=false

  while IFS= read -r line || [[ -n "$line" ]]; do
    case "$line" in
      "---TASK---")
        if [[ "$seen_task" == true ]]; then
          parallel_finalize_task "$spec_dir" "$order_file" "$current_content" "$current_id" "$current_files" "$current_dependencies" || return 1
        fi
        current_content="$(mktemp)"
        current_id=""
        current_files=""
        current_dependencies=""
        mode="meta"
        seen_task=true
        ;;
      "---CONTENT---")
        [[ "$seen_task" == true ]] || { echo "[ERROR] Found ---CONTENT--- before ---TASK---." >&2; return 1; }
        mode="content"
        ;;
      *)
        if [[ "$mode" == "meta" ]]; then
          case "$line" in
            id:*) current_id="${line#id:}" ;;
            files:*) current_files="${line#files:}" ;;
            dependencies:*) current_dependencies="${line#dependencies:}" ;;
            "") ;;
            *) echo "[ERROR] Unsupported parallel task metadata: $line" >&2; return 1 ;;
          esac
        elif [[ "$mode" == "content" ]]; then
          printf '%s\n' "$line" >> "$current_content"
        elif [[ -n "$(trim_whitespace "$line")" ]]; then
          echo "[ERROR] Parallel file content must start with ---TASK---." >&2
          return 1
        fi
        ;;
    esac
  done < "$source_file"

  if [[ "$seen_task" == true ]]; then
    parallel_finalize_task "$spec_dir" "$order_file" "$current_content" "$current_id" "$current_files" "$current_dependencies" || return 1
  fi

  [[ -s "$order_file" ]] || { echo "[ERROR] Parallel file contains no tasks: $source_file" >&2; return 1; }

  while IFS= read -r id; do
    dep_line="$(cat "$(parallel_task_path "$spec_dir" "$id" "dependencies")")"
    IFS=',' read -r -a dep_items <<< "$dep_line"
    for dep in "${dep_items[@]}"; do
      trimmed="$(trim_whitespace "$dep")"
      [[ -z "$trimmed" ]] && continue
      if [[ ! -d "$(parallel_task_path "$spec_dir" "$trimmed" "")" ]]; then
        echo "[ERROR] Parallel task '$id' depends on unknown task '$trimmed'." >&2
        return 1
      fi
    done
  done < "$order_file"
}

build_parallel_layers() {
  local spec_dir="$1" layers_dir="$2"
  local remaining="$spec_dir/remaining.list" completed="$spec_dir/completed.list"
  local ready="$spec_dir/ready.list" next_remaining="$spec_dir/next-remaining.list"
  local layer_number=0 id deps ready_count remaining_count layer_file

  mkdir -p "$layers_dir"
  cp "$spec_dir/tasks.list" "$remaining"
  : > "$completed"

  while [[ -s "$remaining" ]]; do
    : > "$ready"
    while IFS= read -r id; do
      deps="$(cat "$(parallel_task_path "$spec_dir" "$id" "dependencies")")"
      if parallel_deps_satisfied "$deps" "$completed"; then
        printf '%s\n' "$id" >> "$ready"
      fi
    done < "$remaining"

    ready_count="$(wc -l < "$ready" | tr -d ' ')"
    remaining_count="$(wc -l < "$remaining" | tr -d ' ')"
    if [[ "$ready_count" == "0" ]]; then
      echo "[ERROR] Parallel task dependency cycle detected." >&2
      return 1
    fi

    layer_number=$((layer_number + 1))
    layer_file="$layers_dir/layer-$(printf '%03d' "$layer_number").list"
    cp "$ready" "$layer_file"
    cat "$ready" >> "$completed"

    grep -Fxv -f "$ready" "$remaining" > "$next_remaining" || true
    mv "$next_remaining" "$remaining"

    if [[ "$ready_count" == "$remaining_count" ]]; then
      : > "$remaining"
    fi
  done
}

run_parallel_task() {
  local spec_dir="$1" sub_task_id="$2" output_dir="$3" result_dir="$4"
  local script_path="$5" files content_file output_file log_file status_file duration_file
  local prompt start_time end_time status child_args=()

  files="$(cat "$(parallel_task_path "$spec_dir" "$sub_task_id" "files")")"
  content_file="$(parallel_task_path "$spec_dir" "$sub_task_id" "content")"
  output_file="$output_dir/${sub_task_id}.md"
  log_file="$result_dir/${sub_task_id}.log"
  status_file="$result_dir/${sub_task_id}.status"
  duration_file="$result_dir/${sub_task_id}.duration"

  prompt="You may ONLY modify these files: ${files}. Modifying any other file is a violation."$'\n\n'"$(cat "$content_file")"

  child_args=(--workspace "$workspace" --full-auto --timeout "$timeout_seconds" --retry "$retry_count" --output "$output_file")
  [[ -n "$model" ]] && child_args+=(--model "$model")
  [[ -n "$reasoning_effort" ]] && child_args+=(--reasoning "$reasoning_effort")
  [[ -n "$role" ]] && child_args+=(--role "$role")
  [[ -n "$files" ]] && child_args+=(--file "$files")

  start_time="$(date +%s)"
  set +e
  printf '%s' "$prompt" | "$script_path" "${child_args[@]}" > "$log_file" 2>&1
  status=$?
  set -e
  end_time="$(date +%s)"

  printf '%s\n' "$status" > "$status_file"
  printf '%ss\n' "$((end_time - start_time))" > "$duration_file"

  if (( status != 0 )) && [[ ! -s "$output_file" ]]; then
    {
      echo "# Parallel Task Failed: $sub_task_id"
      echo
      echo "Exit code: $status"
      echo
      echo '```text'
      tail -n 40 "$log_file" 2>/dev/null || true
      echo '```'
    } > "$output_file"
  fi
}

mark_parallel_task_skipped() {
  local sub_task_id="$1" output_dir="$2" result_dir="$3" reason="$4"
  local output_file="$output_dir/${sub_task_id}.md"
  printf 'SKIPPED\n' > "$result_dir/${sub_task_id}.status"
  printf '0s\n' > "$result_dir/${sub_task_id}.duration"
  {
    echo "# Parallel Task Skipped: $sub_task_id"
    echo
    echo "$reason"
  } > "$output_file"
}

parallel_status_label() {
  local status="$1"
  case "$status" in
    0) echo "✅ OK" ;;
    125) echo "❌ RETRY_EXHAUSTED" ;;
    SKIPPED) echo "⏭ SKIPPED" ;;
    *) echo "❌ FAIL" ;;
  esac
}

write_parallel_summary() {
  local spec_dir="$1" output_dir="$2" result_dir="$3" summary_path="$4"
  local id status files duration files_count output_file

  {
    echo "## Parallel Execution Summary"
    echo
    echo "| Task ID | Status | Files | Duration |"
    echo "|---------|--------|-------|----------|"
    while IFS= read -r id; do
      status="$(cat "$result_dir/${id}.status" 2>/dev/null || echo "SKIPPED")"
      files="$(cat "$(parallel_task_path "$spec_dir" "$id" "files")")"
      files_count="$(parallel_files_count "$files")"
      duration="$(cat "$result_dir/${id}.duration" 2>/dev/null || echo "0s")"
      echo "| $id | $(parallel_status_label "$status") | $files_count | $duration |"
    done < "$spec_dir/tasks.list"
    echo

    while IFS= read -r id; do
      output_file="$output_dir/${id}.md"
      echo "### $id"
      echo
      if [[ -s "$output_file" ]]; then
        cat "$output_file"
      else
        echo "(no output captured)"
      fi
      echo
    done < "$spec_dir/tasks.list"
  } > "$summary_path"
}

_write_task_json() {
  local status="$1" exit_code="$2" retries="$3" phase="$4"
  local task_dir task_json tmp_json updated_at current_status final_status
  [[ -z "$task_id" ]] && return 0

  task_dir="$workspace/.cgpt/tasks/$task_id"
  task_json="$task_dir/task.json"
  tmp_json="$(mktemp)"
  updated_at="$(date -u +"%Y-%m-%dT%H:%M:%SZ")"
  mkdir -p "$task_dir"

  if [[ ! -s "$task_json" ]] || ! jq empty "$task_json" >/dev/null 2>&1; then
    printf '{}\n' > "$tmp_json"
  else
    cp "$task_json" "$tmp_json"
  fi

  current_status="$(jq -r ' .status // empty ' "$tmp_json" 2>/dev/null || true)"
  final_status="$status"
  if [[ "$status" == "completed" && "$current_status" == "in_progress" ]]; then
    final_status="in_progress"
  fi

  local session_arg=""
  [[ "$phase" == "execution" && -n "${thread_id:-}" ]] && session_arg="$thread_id"

  jq \
    --arg id "$task_id" \
    --arg status "$final_status" \
    --arg sessionId "$session_arg" \
    --arg outputPath "$output_path" \
    --arg role "$role" \
    --arg updatedAt "$updated_at" \
    --argjson exitCode "$exit_code" \
    --argjson retries "$retries" \
    --arg phase "$phase" \
    '. + {
      id: $id,
      status: $status,
      lastPhase: $phase,
      outputPath: $outputPath,
      exitCode: $exitCode,
      retries: $retries,
      updatedAt: $updatedAt
    } + (if $sessionId != "" then {sessionId: $sessionId} else {} end)
      + (if $role != "" then {role: $role} else {} end)' \
    "$tmp_json" > "$task_json"
  rm -f "$tmp_json"
}

update_parallel_task_state() {
  local status="$1" exit_code="$2"
  _write_task_json "$status" "$exit_code" 0 "parallel_execution"
}

execute_parallel() {
  local parallel_source="$1"
  local temp_root spec_dir layers_dir result_dir output_dir script_path layer_file
  local id status final_status exhausted_retries failed_tasks deps

  [[ -n "$task_id" ]] || { echo "[ERROR] --parallel requires --task-id so subtask outputs can be written under .cgpt/tasks/<id>/outputs." >&2; return 2; }

  parallel_source="$(resolve_file_ref "$workspace" "$parallel_source")"
  temp_root="$(mktemp -d)"
  _temp_dirs+=("$temp_root")
  spec_dir="$temp_root/specs"
  layers_dir="$temp_root/layers"
  result_dir="$temp_root/results"
  output_dir="$workspace/.cgpt/tasks/$task_id/outputs"
  script_path="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/$(basename "${BASH_SOURCE[0]}")"
  failed_tasks="$temp_root/failed.list"
  mkdir -p "$result_dir" "$output_dir"
  : > "$failed_tasks"

  parse_parallel_file "$parallel_source" "$spec_dir" || return 2
  build_parallel_layers "$spec_dir" "$layers_dir" || return 2

  final_status=0
  exhausted_retries=false

  for layer_file in "$layers_dir"/layer-*.list; do
    [[ -e "$layer_file" ]] || continue

    while IFS= read -r id; do
      deps="$(cat "$(parallel_task_path "$spec_dir" "$id" "dependencies")")"
      if parallel_deps_failed "$deps" "$failed_tasks"; then
        mark_parallel_task_skipped "$id" "$output_dir" "$result_dir" "Skipped because one or more dependencies failed."
        printf '%s\n' "$id" >> "$failed_tasks"
        continue
      fi
      echo "[codex] starting parallel task: $id" >&2
      run_parallel_task "$spec_dir" "$id" "$output_dir" "$result_dir" "$script_path" &
    done < "$layer_file"

    wait || true

    while IFS= read -r id; do
      status="$(cat "$result_dir/${id}.status" 2>/dev/null || echo 2)"
      if [[ "$status" != "0" ]]; then
        final_status=2
        [[ "$status" == "125" ]] && exhausted_retries=true
        grep -Fxq "$id" "$failed_tasks" || printf '%s\n' "$id" >> "$failed_tasks"
      fi
    done < "$layer_file"
  done

  write_parallel_summary "$spec_dir" "$output_dir" "$result_dir" "$output_path"

  if [[ "$exhausted_retries" == true ]]; then
    return 125
  fi
  return "$final_status"
}

print_stderr_tail() {
  echo "[codex] stderr tail:" >&2
  if [[ -s "$stderr_file" ]]; then
    tail -n 10 "$stderr_file" >&2
  else
    echo "(empty)" >&2
  fi
}

stderr_has_network_error() {
  [[ -s "$stderr_file" ]] || return 1
  grep -Eiq 'network|connection (reset|refused|closed|timed out)|econnreset|etimedout|enotfound|eai_again|dns|tls|ssl|fetch failed|temporarily unavailable' "$stderr_file"
}

stderr_has_user_error() {
  [[ -s "$stderr_file" ]] || return 1
  grep -Eiq 'user (cancelled|canceled|aborted|rejected|denied)|cancelled by user|canceled by user|operation cancelled|operation canceled|approval (denied|required)|not approved' "$stderr_file"
}

retry_reason_for() {
  local exit_code="$1"
  if stderr_has_user_error; then
    return 1
  fi
  if (( exit_code == 124 )); then
    echo "timeout"
    return 0
  fi
  if (( exit_code == 1 )) && [[ ! -s "$json_file" ]]; then
    echo "empty output"
    return 0
  fi
  if (( exit_code != 0 )) && stderr_has_network_error; then
    echo "network error"
    return 0
  fi
  return 1
}

# --- Parse arguments ---

workspace="${PWD}"
task_text=""
model=""
reasoning_effort=""
sandbox_mode=""
read_only=false
full_auto=true
output_path=""
session_id=""
parallel_file=""
timeout_seconds=7200
retry_count=0
role=""
task_id=""
file_refs=()

while [[ $# -gt 0 ]]; do
  case "$1" in
    -w|--workspace)   workspace="${2:-}"; shift 2 ;;
    -t|--task)        task_text="${2:-}"; shift 2 ;;
    -f|--file|--focus) append_file_refs "${2:-}"; shift 2 ;;
    --parallel)       parallel_file="${2:-}"; shift 2 ;;
    --model)          model="${2:-}"; shift 2 ;;
    --reasoning)      reasoning_effort="${2:-}"; shift 2 ;;
    --sandbox)        sandbox_mode="${2:-}"; full_auto=false; shift 2 ;;
    --read-only)      read_only=true; full_auto=false; shift ;;
    --full-auto)      full_auto=true; shift ;;
    --timeout)        timeout_seconds="${2:-}"; shift 2 ;;
    --retry)          retry_count="${2:-}"; shift 2 ;;
    --role)           role="${2:-}"; shift 2 ;;
    --task-id)        task_id="${2:-}"; shift 2 ;;
    --session)        session_id="${2:-}"; shift 2 ;;
    -o|--output)      output_path="${2:-}"; shift 2 ;;
    -h|--help)        usage; exit 0 ;;
    -*)               echo "[ERROR] Unknown option: $1" >&2; usage >&2; exit 1 ;;
    *)                if [[ -z "$task_text" ]]; then task_text="$1"; shift; else echo "[ERROR] Unexpected argument: $1" >&2; usage >&2; exit 1; fi ;;
  esac
done

require_cmd codex
require_cmd jq

# --- Validate inputs ---

if [[ ! -d "$workspace" ]]; then
  echo "[ERROR] Workspace does not exist: $workspace" >&2; exit 1
fi
workspace="$(cd "$workspace" && pwd)"

if ! is_positive_integer "$timeout_seconds"; then
  echo "[ERROR] --timeout must be a positive integer: $timeout_seconds" >&2; exit 1
fi

if ! is_nonnegative_integer "$retry_count"; then
  echo "[ERROR] --retry must be a non-negative integer: $retry_count" >&2; exit 1
fi

if [[ -n "$task_id" ]] && ! is_valid_task_id "$task_id"; then
  echo "[ERROR] --task-id must use letters, numbers, dots, underscores, or hyphens, and must start with a letter or number: $task_id" >&2; exit 1
fi

if [[ -n "$role" ]] && ! role_template "$role" >/dev/null; then
  echo "[ERROR] --role must be one of: builder, reviewer, researcher, planner" >&2; exit 1
fi

if [[ -n "$parallel_file" && -n "$session_id" ]]; then
  echo "[ERROR] --parallel cannot be combined with --session." >&2; exit 1
fi

if [[ -n "$parallel_file" && -n "$task_text" ]]; then
  echo "[ERROR] --parallel cannot be combined with task text." >&2; exit 1
fi

if [[ -z "$parallel_file" && -z "$task_text" && ! -t 0 ]]; then
  task_text="$(cat)"
fi
task_text="$(trim_whitespace "$task_text")"

if [[ -z "$parallel_file" && -z "$task_text" ]]; then
  echo "[ERROR] Request text is empty. Pass a positional arg, --task, or stdin." >&2; exit 1
fi

# --- Prepare output path ---

if [[ -z "$output_path" ]]; then
  timestamp="$(date -u +"%Y%m%d-%H%M%S")"
  skill_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
  output_path="$skill_dir/.runtime/${timestamp}.md"
fi
mkdir -p "$(dirname "$output_path")"

if [[ -n "$parallel_file" ]]; then
  set +e
  execute_parallel "$parallel_file"
  parallel_exit_code=$?
  set -e
  if (( parallel_exit_code == 0 )); then
    update_parallel_task_state "completed" 0
  else
    update_parallel_task_state "failed" "$parallel_exit_code"
  fi
  echo "output_path=$output_path"
  exit "$parallel_exit_code"
fi

# --- Build file context block ---

file_block=""
if (( ${#file_refs[@]} > 0 )); then
  file_block=$'\nPriority files (read these first before making changes):'
  for ref in "${file_refs[@]}"; do
    resolved="$(resolve_file_ref "$workspace" "$ref")"
    [[ -z "$resolved" ]] && continue
    exists_tag="missing"
    [[ -e "$resolved" ]] && exists_tag="exists"
    file_block+=$'\n- '"${resolved} (${exists_tag})"
  done
fi

# --- Build prompt ---

prompt="$task_text"
if [[ -n "$role" ]]; then
  prompt="[Role: ${role}]"$'\n'"$(role_template "$role")"$'\n\n'"$prompt"
fi
if [[ -n "$file_block" ]]; then
  prompt+=$'\n'"$file_block"
fi

# --- Determine reasoning effort ---

if [[ -z "$reasoning_effort" ]]; then
  reasoning_effort="medium"
fi

# --- Build codex command ---

if [[ -n "$session_id" ]]; then
  # Resume mode: continue a previous session
  cmd=(codex exec resume --skip-git-repo-check --json -c "model_reasoning_effort=\"$reasoning_effort\"")
  if [[ "$read_only" == true ]]; then
    cmd+=(--sandbox read-only)
  elif [[ -n "$sandbox_mode" ]]; then
    cmd+=(--sandbox "$sandbox_mode")
  elif [[ "$full_auto" == true ]]; then
    cmd+=(--full-auto)
  fi
  [[ -n "$model" ]] && cmd+=(-m "$model")
  cmd+=("$session_id")
else
  # New session
  cmd=(codex exec --cd "$workspace" --skip-git-repo-check --json -c "model_reasoning_effort=\"$reasoning_effort\"")
  if [[ "$read_only" == true ]]; then
    cmd+=(--sandbox read-only)
  elif [[ -n "$sandbox_mode" ]]; then
    cmd+=(--sandbox "$sandbox_mode")
  elif [[ "$full_auto" == true ]]; then
    cmd+=(--full-auto)
  fi
  [[ -n "$model" ]] && cmd+=(-m "$model")
fi

# --- Progress watcher function ---

print_progress() {
  local line="$1"
  local item_type cmd_str preview
  # Fast string checks before calling jq
  case "$line" in
    *'"item.started"'*'"command_execution"'*)
      cmd_str=$(printf '%s' "$line" | jq -r '.item.command // empty' 2>/dev/null | sed 's|^/bin/zsh -lc ||; s|^/bin/bash -c ||' | cut -c1-100)
      [[ -n "$cmd_str" ]] && echo "[codex] > $cmd_str" >&2
      ;;
    *'"item.completed"'*'"agent_message"'*)
      preview=$(printf '%s' "$line" | jq -r '.item.text // empty' 2>/dev/null | head -1 | cut -c1-120)
      [[ -n "$preview" ]] && echo "[codex] $preview" >&2
      ;;
  esac
}

# --- Execute and capture JSON output ---

stderr_file="$(mktemp)"
json_file="$(mktemp)"
prompt_file="$(mktemp)"
_temp_files=("$stderr_file" "$json_file" "$prompt_file")
_temp_dirs=()
trap 'rm -f "${_temp_files[@]}"; rm -rf "${_temp_dirs[@]}"' EXIT

# Write prompt to a temp file and pipe from there to avoid shell argument
# length issues and encoding problems with very long or multi-byte prompts.
printf "%s" "$prompt" > "$prompt_file"

process_json_line() {
  local line="$1" cleaned
  # Strip terminal artifacts: CR, EOF marker
  cleaned="${line//$'\r'/}"
  cleaned="${cleaned//$'\004'/}"
  # Strip ANSI escape sequences via pure bash parameter expansion
  while [[ "$cleaned" =~ $'\x1b'\[([0-9\;]*)([a-zA-Z]) ]]; do
    cleaned="${cleaned//$'\x1b'\[${BASH_REMATCH[1]}${BASH_REMATCH[2]}/}"
  done
  # Find the first '{' and discard anything before it (noise prefix)
  local brace_idx="${cleaned%%\{*}"
  if [[ -n "$brace_idx" && "$brace_idx" != "$cleaned" ]]; then
    cleaned="${cleaned:${#brace_idx}}"
  fi
  [[ -z "$cleaned" ]] && return 0
  [[ "$cleaned" != \{* ]] && return 0
  printf '%s\n' "$cleaned" >> "$json_file"
  case "$cleaned" in
    *'"item.started"'*|*'"item.completed"'*) print_progress "$cleaned" ;;
  esac
}

run_with_seconds_timeout() {
  local script_command="$1" pid status
  SECONDS=0
  script -q -e -c "$script_command" /dev/null 2>>"$stderr_file" > >(
    while IFS= read -r line; do
      process_json_line "$line"
    done
  ) &
  pid=$!
  while kill -0 "$pid" 2>/dev/null; do
    if (( SECONDS >= timeout_seconds )); then
      echo "[ERROR] Codex timed out after ${timeout_seconds}s" >&2
      kill "$pid" 2>/dev/null || true
      wait "$pid" 2>/dev/null || true
      return 124
    fi
    sleep 1
  done
  wait "$pid"
  status=$?
  return "$status"
}

run_codex_once() {
  local wrapper_script status quoted_cmd
  : > "$stderr_file"
  : > "$json_file"

  printf -v quoted_cmd '%q ' "${cmd[@]}"

  # Build a safe wrapper script to avoid shell quoting issues with workspace paths
  wrapper_script="$(mktemp)"
  cat > "$wrapper_script" <<WRAPPER
#!/usr/bin/env bash
cd ${workspace@Q} || exit 1
${quoted_cmd}< ${prompt_file@Q} 2>${stderr_file@Q}
WRAPPER
  chmod +x "$wrapper_script"

  set +e
  if command -v timeout >/dev/null 2>&1; then
    timeout "$timeout_seconds" script -q -e -c "$wrapper_script" /dev/null 2>>"$stderr_file" | while IFS= read -r line; do
      process_json_line "$line"
    done
    status=${PIPESTATUS[0]}
  else
    run_with_seconds_timeout "$wrapper_script"
    status=$?
  fi
  set -e

  rm -f "$wrapper_script"

  if (( status == 124 )); then
    echo "[ERROR] Codex timed out after ${timeout_seconds}s" >> "$stderr_file"
    return 124
  fi

  if [[ -s "$stderr_file" ]] && grep -q '\[ERROR\]' "$stderr_file" 2>/dev/null; then
    return 1
  fi

  return "$status"
}

write_output_file() {
  # Extract thread_id and collect all completed items: file changes, tool calls, and agent messages.
  # This gives full visibility into what codex actually did, not just the last message.
  thread_id="$(jq -r 'select(.type == "thread.started") | .thread_id' < "$json_file" | head -1)"

  {
    # 1. Show command executions (shell commands codex ran)
    jq -r '
      select(.type == "item.completed" and .item.type == "command_execution")
      | .item
      | "### Shell: `" + (.command // "unknown" | gsub("^/bin/zsh -lc "; "") | gsub("^/bin/bash -c "; ""))[0:200] + "`\n" + (.aggregated_output // "" | .[0:500])
    ' < "$json_file" 2>/dev/null

    # 2. Show file write/patch operations (tool_call style, if any)
    jq -r '
      select(.type == "item.completed" and .item.type == "tool_call")
      | .item
      | if .name == "write_file" then
          "### File written: " + (.arguments | fromjson | .path // "unknown")
        elif .name == "patch_file" then
          "### File patched: " + (.arguments | fromjson | .path // "unknown")
        elif .name == "shell" then
          "### Shell: `" + (.arguments | fromjson | .command // "unknown")[0:200] + "`\n" + (.output // "" | .[0:500])
        else empty
        end
    ' < "$json_file" 2>/dev/null

    # 3. Show all agent messages (not just the last one)
    jq -r '
      select(.type == "item.completed" and .item.type == "agent_message")
      | .item.text
    ' < "$json_file" 2>/dev/null
  } > "$output_path"

  # If nothing was captured, write a fallback
  if [[ ! -s "$output_path" ]]; then
    echo "(no response from codex)" > "$output_path"
  fi
}

update_task_state() {
  local status="$1" exit_code="$2" retries_used="$3"
  _write_task_json "$status" "$exit_code" "$retries_used" "execution"
}

# --- Execute with retry policy ---

thread_id=""
attempt=0
retries_used=0
last_exit_code=0
exhausted_retries=false

while true; do
  attempt=$((attempt + 1))
  if run_codex_once; then
    last_exit_code=0
  else
    last_exit_code=$?
  fi

  if (( last_exit_code == 0 )); then
    break
  fi

  reason=""
  if reason="$(retry_reason_for "$last_exit_code")" && (( retries_used < retry_count )); then
    print_stderr_tail
    retries_used=$((retries_used + 1))
    echo "[codex] retry ${retries_used}/${retry_count} after ${reason}..." >&2
    sleep 5
    continue
  fi

  if [[ -n "$reason" ]] && (( retry_count > 0 )) && (( retries_used >= retry_count )); then
    exhausted_retries=true
  fi
  break
done

if (( last_exit_code == 0 )); then
  if [[ -s "$stderr_file" ]]; then
    cat "$stderr_file" >&2
  fi
  write_output_file
  update_task_state "completed" 0 "$retries_used"
  if [[ -n "$thread_id" ]]; then
    echo "session_id=$thread_id"
  fi
  echo "output_path=$output_path"
  exit 0
fi

print_stderr_tail
if [[ "$exhausted_retries" == true ]]; then
  if (( last_exit_code == 124 )); then
    update_task_state "timeout" "$last_exit_code" "$retries_used"
  else
    update_task_state "failed" "$last_exit_code" "$retries_used"
  fi
  exit 125
fi
if (( last_exit_code == 124 )); then
  update_task_state "timeout" 124 "$retries_used"
  exit 124
fi
update_task_state "failed" "$last_exit_code" "$retries_used"
exit 2
