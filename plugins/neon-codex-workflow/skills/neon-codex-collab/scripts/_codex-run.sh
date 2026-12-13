#!/usr/bin/env bash
set -euo pipefail

if [ "${NEON_CODEX_AGY_FALLBACK:-0}" = "1" ]; then
  echo "Error: recursive invocation of neon-codex-collab script inside Antigravity fallback reviewer is forbidden" >&2
  exit 126
fi

usage() {
  cat <<'EOF' >&2
Usage:
  codex-review.sh [--cd <dir>] [--resume <session_id>] [--backend <auto|codex|agy>] (--prompt-file <file> | <prompt> | -)
  codex-worker.sh [--cd <dir>] [--resume <session_id>] [--worktree] (--prompt-file <file> | <prompt> | -)

Options:
  --cd <dir>                Working directory (default: current directory)
  --resume <id>             Resume an existing session ID (Codex <id>/codex:<id>, or Antigravity agy:<id>; cannot combine with --worktree)
  --prompt-file <file>      Read prompt from file (recommended for multiline prompts)
  --worktree                (worker mode only, new session only) Run Codex in a new managed Git worktree
  --backend <mode>          (review mode only) auto (default: Codex first, fallback to Antigravity Carbon High), codex, or agy
  --model <id>              Override Codex model (default: gpt-6.1-sol)
  --effort <level>          Override Codex reasoning effort (default: ultra)
  --fallback-model <id>     Override Antigravity fallback review model (default: gemini-4-carbon-high)
  --fallback-effort <level> Override Antigravity fallback reasoning effort (default: high)
  --agy-timeout <duration>  Optional print timeout for Antigravity CLI fallback (default: 0s)
  -h, --help                Show this help
EOF
}

if [ "$#" -lt 1 ]; then
  echo "Error: missing internal mode argument (use codex-review.sh or codex-worker.sh)" >&2
  exit 2
fi

MODE="$1"
shift

case "$MODE" in
  review)
    SANDBOX_MODE="read-only"
    BACKEND="${NEON_REVIEW_BACKEND:-auto}"
    ;;
  worker)
    SANDBOX_MODE="workspace-write"
    BACKEND="codex"
    ;;
  *)
    echo "Error: invalid internal mode: $MODE (expected review or worker)" >&2
    exit 2
    ;;
esac

WORKDIR=""
RESUME_ID=""
PROMPT_FILE=""
USE_WORKTREE="0"
FALLBACK_MODEL_EXPLICIT="0"
FALLBACK_EFFORT_EXPLICIT="0"
MODEL="${CODEX_MODEL:-gpt-6.1-sol}"
EFFORT="${CODEX_EFFORT:-ultra}"
FALLBACK_MODEL="${AGY_REVIEW_MODEL:-gemini-4-carbon-high}"
FALLBACK_EFFORT="${AGY_REVIEW_EFFORT:-high}"
AGY_TIMEOUT="${AGY_REVIEW_TIMEOUT:-0s}"
POSITIONAL_PROMPT=""

while [ "$#" -gt 0 ]; do
  case "$1" in
    --cd)
      [ "$#" -ge 2 ] || { echo "Error: --cd requires a value" >&2; exit 2; }
      WORKDIR="$2"
      shift 2
      ;;
    --resume)
      [ "$#" -ge 2 ] || { echo "Error: --resume requires a value" >&2; exit 2; }
      RESUME_ID="$2"
      shift 2
      ;;
    --prompt-file)
      [ "$#" -ge 2 ] || { echo "Error: --prompt-file requires a value" >&2; exit 2; }
      PROMPT_FILE="$2"
      shift 2
      ;;
    --worktree)
      USE_WORKTREE="1"
      shift
      ;;
    --backend)
      [ "$#" -ge 2 ] || { echo "Error: --backend requires a value" >&2; exit 2; }
      BACKEND="$2"
      shift 2
      ;;
    --model)
      [ "$#" -ge 2 ] || { echo "Error: --model requires a value" >&2; exit 2; }
      MODEL="$2"
      shift 2
      ;;
    --effort)
      [ "$#" -ge 2 ] || { echo "Error: --effort requires a value" >&2; exit 2; }
      EFFORT="$2"
      shift 2
      ;;
    --fallback-model)
      [ "$#" -ge 2 ] || { echo "Error: --fallback-model requires a value" >&2; exit 2; }
      FALLBACK_MODEL="$2"
      FALLBACK_MODEL_EXPLICIT="1"
      shift 2
      ;;
    --fallback-effort)
      [ "$#" -ge 2 ] || { echo "Error: --fallback-effort requires a value" >&2; exit 2; }
      FALLBACK_EFFORT="$2"
      FALLBACK_EFFORT_EXPLICIT="1"
      shift 2
      ;;
    --agy-timeout)
      [ "$#" -ge 2 ] || { echo "Error: --agy-timeout requires a value" >&2; exit 2; }
      AGY_TIMEOUT="$2"
      shift 2
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    --)
      shift
      if [ "$#" -gt 0 ]; then
        POSITIONAL_PROMPT="$*"
      fi
      break
      ;;
    -)
      POSITIONAL_PROMPT="-"
      shift
      ;;
    -*)
      echo "Error: unknown option: $1" >&2
      usage
      exit 2
      ;;
    *)
      if [ -n "$POSITIONAL_PROMPT" ]; then
        POSITIONAL_PROMPT="$POSITIONAL_PROMPT $1"
      else
        POSITIONAL_PROMPT="$1"
      fi
      shift
      ;;
  esac
done

case "$BACKEND" in
  auto|codex|agy)
    ;;
  *)
    echo "Error: invalid --backend value: $BACKEND (expected auto, codex, or agy)" >&2
    exit 2
    ;;
esac

if [ "$MODE" = "worker" ] && [ "$BACKEND" != "codex" ]; then
  echo "Error: worker mode only supports --backend codex (Antigravity Carbon High fallback is review-only)" >&2
  exit 2
fi

if [ "$MODE" = "review" ] && [ "$USE_WORKTREE" = "1" ]; then
  echo "Error: --worktree is only supported in worker mode" >&2
  exit 2
fi

if [ -n "$RESUME_ID" ] && [ "$USE_WORKTREE" = "1" ]; then
  echo "Error: --worktree cannot be combined with --resume" >&2
  exit 2
fi

RESUME_BACKEND=""
RESUME_RAW_ID=""
if [ -n "$RESUME_ID" ]; then
  case "$RESUME_ID" in
    -*)
      echo "Error: invalid --resume session id: $RESUME_ID" >&2
      exit 2
      ;;
    agy:*)
      RESUME_BACKEND="agy"
      RESUME_RAW_ID="${RESUME_ID#agy:}"
      ;;
    codex:*)
      RESUME_BACKEND="codex"
      RESUME_RAW_ID="${RESUME_ID#codex:}"
      ;;
    *)
      RESUME_BACKEND="codex"
      RESUME_RAW_ID="$RESUME_ID"
      ;;
  esac

  case "$RESUME_RAW_ID" in
    ''|-*|*[[:space:]]*)
      echo "Error: invalid --resume session id: $RESUME_ID" >&2
      exit 2
      ;;
  esac

  if [ "$RESUME_BACKEND" = "agy" ]; then
    if [ "$MODE" = "worker" ]; then
      echo "Error: cannot resume an Antigravity review session ($RESUME_ID) in worker mode" >&2
      exit 2
    fi
    if [ "$BACKEND" = "codex" ]; then
      echo "Error: cannot resume an Antigravity session ($RESUME_ID) with --backend codex" >&2
      exit 2
    fi
  fi
fi

case "$EFFORT" in
  ''|*[!A-Za-z0-9_-]*)
    echo "Error: invalid --effort value: $EFFORT" >&2
    exit 2
    ;;
esac

if [ "$FALLBACK_MODEL_EXPLICIT" = "1" ] && [ "$FALLBACK_EFFORT_EXPLICIT" = "0" ] && [ -z "${AGY_REVIEW_EFFORT:-}" ]; then
  FALLBACK_EFFORT=""
fi

case "$FALLBACK_EFFORT" in
  ''|none|low|medium|high|xhigh|max)
    ;;
  *)
    echo "Error: invalid --fallback-effort value: $FALLBACK_EFFORT (expected none|low|medium|high|xhigh|max)" >&2
    exit 2
    ;;
esac

if [ -z "$FALLBACK_MODEL" ]; then
  echo "Error: --fallback-model cannot be empty" >&2
  exit 2
fi

case "$AGY_TIMEOUT" in
  ''|-*|*[!0-9a-zA-Z.]*)
    echo "Error: invalid --agy-timeout value: $AGY_TIMEOUT (expected Go duration such as 0s, 90s, 10m)" >&2
    exit 2
    ;;
esac

if [ -n "$PROMPT_FILE" ] && [ -n "$POSITIONAL_PROMPT" ]; then
  echo "Error: pass either --prompt-file or a positional prompt, not both" >&2
  exit 2
fi

if [ -z "$WORKDIR" ]; then
  WORKDIR="$(pwd)"
fi

if [ ! -d "$WORKDIR" ]; then
  echo "Error: working directory does not exist: $WORKDIR" >&2
  exit 2
fi
WORKDIR="$(CDPATH='' cd -- "$WORKDIR" && pwd)"

resolve_binary() {
  local name="$1"
  local fallback_path="$2"
  local bin
  bin="$(command -v "$name" 2>/dev/null || true)"
  if [ -z "$bin" ] && [ -x "$fallback_path" ]; then
    bin="$fallback_path"
  fi
  if [ -z "$bin" ]; then
    printf ''
    return 0
  fi
  case "$bin" in
    /*)
      ;;
    */*)
      bin="$(CDPATH='' cd -- "$(dirname -- "$bin")" && pwd)/$(basename -- "$bin")"
      ;;
    *)
      if [ -x "./$bin" ]; then
        bin="$(pwd)/$bin"
      fi
      ;;
  esac
  printf '%s' "$bin"
}

TMP_DIR="$(mktemp -d "${TMPDIR:-/tmp}/neon-codex.XXXXXX")"
cleanup() {
  rm -rf "$TMP_DIR"
}
trap cleanup EXIT

RESOLVED_PROMPT="$TMP_DIR/prompt.txt"
if [ -n "$PROMPT_FILE" ]; then
  if [ ! -f "$PROMPT_FILE" ]; then
    echo "Error: prompt file does not exist: $PROMPT_FILE" >&2
    exit 2
  fi
  cp -- "$PROMPT_FILE" "$RESOLVED_PROMPT"
elif [ "$POSITIONAL_PROMPT" = "-" ]; then
  cat > "$RESOLVED_PROMPT"
elif [ -n "$POSITIONAL_PROMPT" ]; then
  printf '%s\n' "$POSITIONAL_PROMPT" > "$RESOLVED_PROMPT"
elif [ ! -t 0 ]; then
  cat > "$RESOLVED_PROMPT"
else
  echo "Error: no prompt provided (use --prompt-file <file>, positional text, or stdin)" >&2
  usage
  exit 2
fi

if ! grep -q '[^[:space:]]' "$RESOLVED_PROMPT"; then
  echo "Error: prompt is empty" >&2
  exit 2
fi

CDPATH='' cd -- "$WORKDIR"

extract_first_error_line() {
  local file="$1"
  if [ ! -s "$file" ]; then
    return 0
  fi
  awk 'NF {
    gsub(/\r/, "");
    gsub(/[[:space:]]+/, " ");
    sub(/^ /, "");
    sub(/ $/, "");
    if ($0 != "") {
      print substr($0, 1, 200);
      exit;
    }
  }' "$file" 2>/dev/null || true
}

run_agy_review() {
  local agy_conv_id="$1"
  local fallback_reason="$2"
  local resume_fallback="$3"

  local agy_bin
  agy_bin="$(resolve_binary "agy" "$HOME/.local/bin/agy")"
  if [ -z "$agy_bin" ]; then
    if [ -n "$fallback_reason" ]; then
      echo "Error: Codex failed ($fallback_reason) and Antigravity fallback CLI (agy) was not found in PATH or $HOME/.local/bin/agy" >&2
    else
      echo "Error: Antigravity CLI (agy) not found in PATH or $HOME/.local/bin/agy" >&2
    fi
    return 127
  fi

  local json_tool=""
  if command -v jq >/dev/null 2>&1; then
    json_tool="jq"
  elif command -v python3 >/dev/null 2>&1; then
    json_tool="python3"
  else
    echo "Error: Antigravity fallback requires either jq or python3 to encode/parse stream-json" >&2
    return 127
  fi

  local agy_settings="$TMP_DIR/agy-readonly-settings.json"
  cat > "$agy_settings" <<'EOF'
{
  "agentMode": "",
  "toolPermission": "request-review",
  "enableTerminalSandbox": true,
  "permissions": {
    "deny": [
      "write_file(*)",
      "read_url(*)",
      "execute_url(*)",
      "mcp(*)",
      "command(codex)",
      "command(agy)"
    ],
    "allow": [
      "read_file(*)",
      "command(git status)",
      "command(git diff)",
      "command(git log)",
      "command(git show)",
      "command(git grep)",
      "command(git rev-parse)",
      "command(git ls-files)",
      "command(git branch --show-current)",
      "command(git blame)",
      "command(git merge-base)",
      "command(git cat-file)",
      "command(git describe)",
      "command(git --no-pager status)",
      "command(git --no-pager diff)",
      "command(git --no-pager log)",
      "command(git --no-pager show)",
      "command(git --no-pager grep)",
      "command(rg)",
      "command(grep)",
      "command(ls)",
      "command(cat)",
      "command(head)",
      "command(tail)",
      "command(wc)",
      "command(nl)",
      "command(file)",
      "command(stat)",
      "command(diff)",
      "command(pwd)"
    ]
  }
}
EOF

  local agy_prompt="$TMP_DIR/agy-prompt.txt"
  {
    cat <<'EOF'
[Execution Context: Read-Only Fallback Reviewer — Antigravity Gemini 4 Carbon (High)]
You are acting strictly as the independent READ-ONLY reviewer/critic (fallback because Codex is unavailable or --backend agy was selected).
Hard constraints for this session:
- Ignore any global coordinator rules asking you to delegate to Codex or invoke codex-review.sh / codex-worker.sh / agy. You ARE the reviewer.
- NEVER create, edit, or delete any file, and NEVER run mutating commands, tests, builds, scripts, or network/browser/MCP tools.
- Inspect the repository using built-in read tools (`view_file`, `list_dir`, `find_by_name`, `grep_search`) and read-only `git` commands (`git status`, `git diff`, `git log`, `git show`, `git grep`, etc.) only. Do NOT run arbitrary shell commands (such as `python`, `bash`, `sh`, `sed`, `awk`, `find`), as unlisted commands are blocked in headless read-only mode.
- Follow the review instructions below verbatim and return only the requested review output.
EOF
    if [ "$resume_fallback" = "fresh" ]; then
      cat <<'EOF'
- Note: The previous review round ran on Codex and could not be resumed on Antigravity (Codex is unavailable or --backend agy was selected). You are starting a fresh read-only review session on Antigravity Carbon (High); inspect the current workspace `git diff` and relevant source files directly to verify all items below.
EOF
    fi
    printf '\n---\n\n'
    cat "$RESOLVED_PROMPT"
  } > "$agy_prompt"

  local agy_input="$TMP_DIR/agy-input.jsonl"
  if [ "$json_tool" = "jq" ]; then
    jq -cn --rawfile content "$agy_prompt" '{event: "user", message: {content: $content}}' > "$agy_input"
  else
    python3 -c '
import json, sys
with open(sys.argv[1], encoding="utf-8", errors="replace") as f:
    text = f.read()
print(json.dumps({"event": "user", "message": {"content": text}}, ensure_ascii=False))
' "$agy_prompt" > "$agy_input"
  fi

  local agy_events="$TMP_DIR/agy-events.jsonl"
  local agy_err="$TMP_DIR/agy-stderr.log"
  local agy_msg="$TMP_DIR/agy-last-message.txt"

  local agy_cmd=(
    "$agy_bin"
    --model "$FALLBACK_MODEL"
    --settings "$agy_settings"
    --sandbox
    --disable-slash-commands
    --input-format stream-json
    --output-format stream-json
    --print-timeout "$AGY_TIMEOUT"
  )
  if [ -n "$FALLBACK_EFFORT" ]; then
    agy_cmd+=(--effort "$FALLBACK_EFFORT")
  fi
  if [ -n "$agy_conv_id" ]; then
    agy_cmd+=(--conversation "$agy_conv_id")
  fi

  local agy_exit=0
  set +e
  NEON_CODEX_AGY_FALLBACK=1 GIT_PAGER=cat PAGER=cat "${agy_cmd[@]}" < "$agy_input" > "$agy_events" 2> "$agy_err"
  agy_exit=$?
  set -e

  local conv_id=""
  local agy_status=""
  local agy_error=""
  local agy_denied=""
  : > "$agy_msg"

  if [ -s "$agy_events" ]; then
    if [ "$json_tool" = "jq" ]; then
      conv_id="$(jq -Rr 'fromjson? | select(type == "object") | if .event == "result" then (.result.conversation_id // empty) elif .event == "init" then (.conversation_id // empty) else empty end' "$agy_events" 2>/dev/null | tail -n 1 || true)"
      agy_status="$(jq -Rr 'fromjson? | select(type == "object" and .event == "result") | .result.status // empty' "$agy_events" 2>/dev/null | tail -n 1 || true)"
      agy_error="$(jq -Rrs '[split("\n")[] | fromjson? | select(type == "object" and .event == "result")] | (last // {}) | (.result.error // empty) | gsub("[\r\n]+"; " ")' "$agy_events" 2>/dev/null || true)"
      agy_denied="$(jq -Rcr 'fromjson? | select(type == "object" and .event == "result") | (.result.denied_actions // empty) | select(type == "array" and length > 0)' "$agy_events" 2>/dev/null | tail -n 1 || true)"
      jq -Rrs '[split("\n")[] | fromjson? | select(type == "object" and .event == "result")] | (last // {}) | (.result.response // empty)' "$agy_events" 2>/dev/null > "$agy_msg" || true
    else
      local py_meta="$TMP_DIR/agy-meta.txt"
      python3 -c '
import json, sys
events_path, msg_path, meta_path = sys.argv[1:4]
conv_id = ""
status = ""
error = ""
denied = ""
response = ""
with open(events_path, encoding="utf-8", errors="replace") as f:
    for line in f:
        line = line.strip()
        if not line:
            continue
        try:
            obj = json.loads(line)
        except Exception:
            continue
        if not isinstance(obj, dict):
            continue
        ev = obj.get("event")
        if ev == "init" and obj.get("conversation_id"):
            conv_id = str(obj["conversation_id"])
        elif ev == "result" and isinstance(obj.get("result"), dict):
            res = obj["result"]
            if res.get("conversation_id"):
                conv_id = str(res["conversation_id"])
            status = str(res.get("status") or "")
            error = str(res.get("error") or "")
            da = res.get("denied_actions")
            denied = json.dumps(da, ensure_ascii=False) if da else ""
            response = str(res.get("response") or "")
clean_err = " ".join(error.splitlines())
with open(msg_path, "w", encoding="utf-8") as mf:
    mf.write(response)
with open(meta_path, "w", encoding="utf-8") as mt:
    mt.write(f"CONV_ID={conv_id}\nSTATUS={status}\nERROR={clean_err}\nDENIED={denied}\n")
' "$agy_events" "$agy_msg" "$py_meta" 2>/dev/null || true
      if [ -s "$py_meta" ]; then
        conv_id="$(sed -n 's/^CONV_ID=//p' "$py_meta" | head -n 1)"
        agy_status="$(sed -n 's/^STATUS=//p' "$py_meta" | head -n 1)"
        agy_error="$(sed -n 's/^ERROR=//p' "$py_meta" | head -n 1)"
        agy_denied="$(sed -n 's/^DENIED=//p' "$py_meta" | head -n 1)"
      fi
    fi
  fi

  if [ -z "$conv_id" ] && [ -n "$agy_conv_id" ]; then
    conv_id="$agy_conv_id"
  fi

  printf 'BACKEND=agy\n'
  printf 'MODEL=%s\n' "$FALLBACK_MODEL"
  if [ -n "$FALLBACK_EFFORT" ]; then
    printf 'EFFORT=%s\n' "$FALLBACK_EFFORT"
  fi
  if [ -n "$fallback_reason" ]; then
    printf 'FALLBACK_REASON=%s\n' "$fallback_reason"
  fi
  if [ -n "$resume_fallback" ]; then
    printf 'RESUME_FALLBACK=%s\n' "$resume_fallback"
  fi
  if [ -n "$conv_id" ]; then
    printf 'SESSION_ID=agy:%s\n' "$conv_id"
  fi

  local has_response="0"
  if [ -s "$agy_msg" ] && grep -q '[^[:space:]]' "$agy_msg"; then
    has_response="1"
  fi

  if [ "$agy_exit" -ne 0 ] || [ "$agy_status" != "SUCCESS" ] || [ "$has_response" != "1" ]; then
    echo "Error: Antigravity Carbon High review failed (exit=$agy_exit, status=${agy_status:-unknown})" >&2
    if [ -n "$agy_error" ]; then
      echo "Antigravity error: $agy_error" >&2
    fi
    if [ -n "$agy_denied" ]; then
      echo "Antigravity denied_actions: $agy_denied" >&2
    fi
    if [ -s "$agy_err" ]; then
      tail -n 40 "$agy_err" >&2
    fi
    if [ "$has_response" = "1" ]; then
      echo "---"
      cat "$agy_msg"
      printf '\n'
    fi
    if [ "$agy_exit" -ne 0 ]; then
      return "$agy_exit"
    fi
    return 1
  fi

  echo "---"
  cat "$agy_msg"
  printf '\n'
  return 0
}

# Route directly to Antigravity Carbon High when explicitly selected or resuming an agy:<id> session.
if [ "$MODE" = "review" ]; then
  if [ "$BACKEND" = "agy" ] || [ "$RESUME_BACKEND" = "agy" ]; then
    DIRECT_AGY_CONV=""
    DIRECT_RESUME_FALLBACK=""
    if [ "$RESUME_BACKEND" = "agy" ]; then
      DIRECT_AGY_CONV="$RESUME_RAW_ID"
    elif [ "$RESUME_BACKEND" = "codex" ]; then
      DIRECT_RESUME_FALLBACK="fresh"
      echo "Warning: cannot resume Codex session ($RESUME_ID) with --backend agy; starting a fresh Carbon High review session" >&2
    fi
    run_agy_review "$DIRECT_AGY_CONV" "" "$DIRECT_RESUME_FALLBACK"
    exit $?
  fi
fi

CODEX_BIN="$(resolve_binary "codex" "$HOME/.local/bin/codex")"
if [ -z "$CODEX_BIN" ]; then
  CODEX_MISSING_REASON="codex CLI not found in PATH or $HOME/.local/bin/codex"
  if [ "$MODE" = "review" ] && [ "$BACKEND" = "auto" ]; then
    echo "Warning: $CODEX_MISSING_REASON; falling back to Antigravity $FALLBACK_MODEL (${FALLBACK_EFFORT:-default})" >&2
    RESUME_FALLBACK_MODE=""
    if [ -n "$RESUME_RAW_ID" ]; then
      RESUME_FALLBACK_MODE="fresh"
      echo "Warning: cannot resume Codex session ($RESUME_ID) on Antigravity; starting a fresh Carbon High review session" >&2
    fi
    run_agy_review "" "$CODEX_MISSING_REASON" "$RESUME_FALLBACK_MODE"
    exit $?
  fi
  echo "Error: $CODEX_MISSING_REASON" >&2
  exit 127
fi

EVENTS_FILE="$TMP_DIR/events.jsonl"
LAST_MSG_FILE="$TMP_DIR/last_message.txt"
ERR_FILE="$TMP_DIR/stderr.log"

IS_GIT_REPO="0"
if git rev-parse --is-inside-work-tree >/dev/null 2>&1; then
  IS_GIT_REPO="1"
fi

CMD=("$CODEX_BIN" exec)
if [ -n "$RESUME_RAW_ID" ]; then
  CMD+=(resume)
fi

CMD+=(-m "$MODEL" -c "model_reasoning_effort=\"$EFFORT\"" -c "sandbox_mode=\"$SANDBOX_MODE\"")

if [ -z "$RESUME_RAW_ID" ]; then
  CMD+=(-s "$SANDBOX_MODE" -C "$WORKDIR")
fi

if [ "$USE_WORKTREE" = "1" ]; then
  CMD+=(--worktree)
elif [ "$IS_GIT_REPO" = "0" ]; then
  CMD+=(--skip-git-repo-check)
fi

CMD+=(--json -o "$LAST_MSG_FILE")

if [ -n "$RESUME_RAW_ID" ]; then
  CMD+=("$RESUME_RAW_ID" -)
else
  CMD+=(-)
fi

set +e
"${CMD[@]}" < "$RESOLVED_PROMPT" > "$EVENTS_FILE" 2> "$ERR_FILE"
EXIT_CODE=$?
set -e

THREAD_ID=""
if [ -s "$EVENTS_FILE" ]; then
  if command -v jq >/dev/null 2>&1; then
    THREAD_ID="$(jq -Rr 'fromjson? | select(type == "object" and .type == "thread.started") | .thread_id // empty' "$EVENTS_FILE" 2>/dev/null | head -n 1 || true)"
  elif command -v python3 >/dev/null 2>&1; then
    THREAD_ID="$(python3 -c '
import json, sys
for line in open(sys.argv[1], encoding="utf-8", errors="ignore"):
    try:
        obj = json.loads(line)
    except Exception:
        continue
    if isinstance(obj, dict) and obj.get("type") == "thread.started" and obj.get("thread_id"):
        print(obj["thread_id"])
        break
' "$EVENTS_FILE" 2>/dev/null || true)"
  fi
fi

if [ -z "$THREAD_ID" ] && [ -n "$RESUME_RAW_ID" ]; then
  THREAD_ID="$RESUME_RAW_ID"
fi

CODEX_HAS_RESPONSE="0"
if [ -s "$LAST_MSG_FILE" ] && grep -q '[^[:space:]]' "$LAST_MSG_FILE"; then
  CODEX_HAS_RESPONSE="1"
fi

if [ "$EXIT_CODE" -ne 0 ] || [ "$CODEX_HAS_RESPONSE" != "1" ]; then
  FIRST_ERR="$(extract_first_error_line "$ERR_FILE")"
  if [ -z "$FIRST_ERR" ] && [ -s "$EVENTS_FILE" ]; then
    if command -v jq >/dev/null 2>&1; then
      FIRST_ERR="$(jq -Rr 'fromjson? | select(type == "object") | (.error.message // (if .type == "error" then .message else empty end) // empty) | gsub("[\r\n]+"; " ")' "$EVENTS_FILE" 2>/dev/null | tail -n 1 || true)"
    elif command -v python3 >/dev/null 2>&1; then
      FIRST_ERR="$(python3 -c '
import json, sys
msg = ""
for line in open(sys.argv[1], encoding="utf-8", errors="ignore"):
    try:
        obj = json.loads(line)
    except Exception:
        continue
    if not isinstance(obj, dict):
        continue
    err = obj.get("error")
    if isinstance(err, dict) and err.get("message"):
        msg = str(err["message"])
    elif obj.get("type") == "error" and obj.get("message"):
        msg = str(obj["message"])
if msg:
    print(" ".join(msg.split())[:200])
' "$EVENTS_FILE" 2>/dev/null || true)"
    fi
  fi
  if [ "$EXIT_CODE" -ne 0 ]; then
    CODEX_FAIL_REASON="codex exited with code $EXIT_CODE"
  else
    CODEX_FAIL_REASON="codex finished with empty final message"
  fi
  if [ -n "$FIRST_ERR" ]; then
    CODEX_FAIL_REASON="$CODEX_FAIL_REASON ($FIRST_ERR)"
  fi

  if [ "$MODE" = "review" ] && [ "$BACKEND" = "auto" ]; then
    echo "Warning: $CODEX_FAIL_REASON; falling back to Antigravity $FALLBACK_MODEL (${FALLBACK_EFFORT:-default})" >&2
    if [ -s "$ERR_FILE" ]; then
      echo "--- Codex stderr (tail) ---" >&2
      tail -n 20 "$ERR_FILE" >&2
      echo "---" >&2
    fi
    RESUME_FALLBACK_MODE=""
    if [ -n "$RESUME_RAW_ID" ]; then
      RESUME_FALLBACK_MODE="fresh"
      echo "Warning: cannot resume Codex session ($RESUME_ID) on Antigravity; starting a fresh Carbon High review session" >&2
    fi
    run_agy_review "" "$CODEX_FAIL_REASON" "$RESUME_FALLBACK_MODE"
    exit $?
  fi

  printf 'BACKEND=codex\n'
  printf 'MODEL=%s\n' "$MODEL"
  printf 'EFFORT=%s\n' "$EFFORT"
  if [ -n "$THREAD_ID" ]; then
    printf 'SESSION_ID=%s\n' "$THREAD_ID"
  fi
  echo "Error: $CODEX_FAIL_REASON" >&2
  if [ -s "$ERR_FILE" ]; then
    tail -n 40 "$ERR_FILE" >&2
  fi
  if [ "$CODEX_HAS_RESPONSE" = "1" ]; then
    echo "---"
    cat "$LAST_MSG_FILE"
    printf '\n'
  fi
  if [ "$EXIT_CODE" -ne 0 ]; then
    exit "$EXIT_CODE"
  fi
  exit 1
fi

printf 'BACKEND=codex\n'
printf 'MODEL=%s\n' "$MODEL"
printf 'EFFORT=%s\n' "$EFFORT"
if [ -n "$THREAD_ID" ]; then
  printf 'SESSION_ID=%s\n' "$THREAD_ID"
fi
echo "---"
cat "$LAST_MSG_FILE"
printf '\n'
