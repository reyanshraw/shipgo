#!/usr/bin/env bash
# shipgo — safe, scriptable, agent-friendly Git workflow helper
# Compatible with bash 3.2+ (macOS default).
set -uo pipefail

VERSION="1.1.0"
CONFIG_FILE="${SHIPGO_CONFIG:-$HOME/.shipgorc}"

# Exit codes (documented in docs/commands.md)
#   0 ok | 1 error | 2 usage | 3 blocked by a safety rule | 4 aborted by user

# ---------------------------------------------------------------- defaults ---
DEFAULT_REMOTE="origin"
PROTECTED_BRANCHES="main master develop"
CONFIRM_FORCE=true
SECRET_SCAN=true
PROTECT_PUSH="confirm" # confirm | block | allow
DEFAULT_BASE="main"
AUTO_BRANCH=true
STRICT_COMMITS=false
CHANGELOG_FILE="CHANGELOG.md"
REQUIRE_SIGNING=false
ALLOWED_EMAILS=""
MERGE_METHOD="squash"
CONFIG_KEYS="REQUIRE_SIGNING ALLOWED_EMAILS MERGE_METHOD DEFAULT_REMOTE PROTECTED_BRANCHES CONFIRM_FORCE SECRET_SCAN PROTECT_PUSH DEFAULT_BASE AUTO_BRANCH STRICT_COMMITS CHANGELOG_FILE"
SELF="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/$(basename "${BASH_SOURCE[0]}")"
INSIDE="${SHIPGO_INSIDE:-0}"

# Runtime flags (set by global options)
JSON=0
YES="${SHIPGO_YES:-0}"
DRY=0
QUIET=0
NO_SCAN=0
ALLOW_PROTECTED="${SHIPGO_ALLOW_PROTECTED:-0}"
RST=""
B=""
D=""
R=""
G=""
Y=""
C=""
FINDINGS=()

SECRET_RE="(AKIA[0-9A-Z]{16}|-----BEGIN [A-Z ]*PRIVATE KEY-----|gh[pousr]_[A-Za-z0-9]{36,}|xox[baprs]-[A-Za-z0-9-]{10,}|AIza[0-9A-Za-z_-]{35}|sk_live_[0-9A-Za-z]{20,}|(api[_-]?key|secret|token|passw(or)?d)[\"' ]*[:=][\"' ]*[A-Za-z0-9/+_-]{16,})"
RISKY_FILE_RE='(^|/)(\.env(\..+)?|id_rsa|id_ed25519|id_ecdsa|[^/]*\.pem|[^/]*\.p12|[^/]*\.pfx|credentials\.json|\.netrc)$'
SAFE_FILE_RE='\.(example|sample|template|dist)$'
CC_RE='^([a-z]+)(\(([^)]+)\))?(!)?: (.+)$'
SEMVER_RE='^v[0-9]+\.[0-9]+\.[0-9]+(-[0-9A-Za-z.-]+)?$'

# ------------------------------------------------------------------ config ---
load_config() {
  [ -f "$CONFIG_FILE" ] || return 0
  local line k v
  # Parsed as data — never sourced, so a bad config cannot run code.
  while IFS= read -r line || [ -n "$line" ]; do
    case "$line" in '' | \#*) continue ;; esac
    k="${line%%=*}"
    v="${line#*=}"
    k="${k//[[:space:]]/}"
    v="${v%\"}"
    v="${v#\"}"
    case " $CONFIG_KEYS " in
      *" $k "*) printf -v "$k" '%s' "$v" ;;
    esac
  done <"$CONFIG_FILE"
}

# Per-repo config (.shipgo.yml, flat "KEY: value"). A cloned repo is untrusted input,
# so it may only TIGHTEN safety: it can add protected branches, block pushes, turn on strictness.
load_repo_config() {
  local root f line k v p
  root=$(git rev-parse --show-toplevel 2>/dev/null) || return 0
  f="$root/.shipgo.yml"
  [ -f "$f" ] || return 0
  while IFS= read -r line || [ -n "$line" ]; do
    case "$line" in '' | \#* | ' '* ) continue ;; esac
    k="${line%%:*}"
    v="${line#*:}"
    k="${k//[[:space:]]/}"
    v="${v#"${v%%[![:space:]]*}"}"
    v="${v%"${v##*[![:space:]]}"}"
    case "$v" in \"*\") v="${v#\"}"; v="${v%\"}" ;; \'*\') v="${v#\'}"; v="${v%\'}" ;; esac
    case " $CONFIG_KEYS " in *" $k "*) ;; *) continue ;; esac
    case "$k" in
      PROTECTED_BRANCHES)
        set -f
        for p in $v; do case " $PROTECTED_BRANCHES " in *" $p "*) ;; *) PROTECTED_BRANCHES="$PROTECTED_BRANCHES $p" ;; esac; done
        set +f
        continue
        ;;
      SECRET_SCAN | CONFIRM_FORCE | REQUIRE_SIGNING) [ "$v" = false ] && { warn ".shipgo.yml: ignored $k=false (repo config may only tighten safety)"; continue; } ;;
      PROTECT_PUSH) [ "$v" = allow ] && { warn ".shipgo.yml: ignored PROTECT_PUSH=allow (repo config may only tighten safety)"; continue; } ;;
    esac
    printf -v "$k" '%s' "$v"
  done <"$f"
}

setup_colors() {
  if [ -t 1 ] && [ -z "${NO_COLOR:-}" ] && [ "$JSON" = 0 ]; then
    RST=$'\033[0m'
    B=$'\033[1m'
    D=$'\033[2m'
    R=$'\033[31m'
    G=$'\033[32m'
    Y=$'\033[33m'
    C=$'\033[36m'
  fi
}

# ------------------------------------------------------------------ output ---
jesc() {
  local s="$1"
  s="${s//\\/\\\\}"
  s="${s//\"/\\\"}"
  s="${s//$'\n'/\\n}"
  s="${s//$'\t'/\\t}"
  s="${s//$'\r'/}"
  printf '%s' "$s"
}
jstr() { printf '"%s"' "$(jesc "$1")"; }
jval() { # key value
  case "$1" in
    ahead | behind | code | count | commits | files | findings | staged | unstaged | untracked)
      if [[ $2 =~ ^(0|[1-9][0-9]*)$ ]]; then
        printf '%s' "$2"
        return
      fi
      ;;
  esac
  case "$2" in
    true | false | null) printf '%s' "$2" ;;
    *) jstr "$2" ;;
  esac
}
jobj() { # k v k v ...
  local out="{" first=1 k v
  while [ $# -ge 2 ]; do
    k="$1"
    v="$2"
    shift 2
    [ "$first" = 1 ] || out+=","
    first=0
    out+="\"$k\":$(jval "$k" "$v")"
  done
  printf '%s}\n' "$out"
}
result() {
  [ "$JSON" = 1 ] && jobj "$@"
  return 0
}

_say() { if [ "$JSON" = 1 ]; then printf '%s\n' "$*" >&2; else printf '%s\n' "$*"; fi; }
info() { [ "$QUIET" = 1 ] || _say "${C}[*]${RST} $*"; }
ok() { [ "$QUIET" = 1 ] || _say "${G}[OK]${RST} $*"; }
warn() { printf '%s\n' "${Y}[!]${RST} $*" >&2; }
err() { printf '%s\n' "${R}[X]${RST} $*" >&2; }
die_c() {
  local c="$1"
  shift
  err "$*"
  [ "$JSON" = 1 ] && jobj ok false error "$*" code "$c"
  exit "$c"
}
die() { die_c 1 "$@"; }
blocked() { die_c 3 "$@"; }
usage_err() { die_c 2 "$@"; }
title() { _say ""; _say "${B}${C}== $* ==${RST}"; }
hr() { _say "${D}------------------------------------------------${RST}"; }

aborted() {
  info "Aborted."
  result ok false aborted true
  return 4
}

confirm() {
  [ "$DRY" = 1 ] && return 0
  [ "$YES" = 1 ] && return 0
  if [ ! -t 0 ]; then
    warn "Non-interactive shell: re-run with --yes to confirm: $1"
    return 1
  fi
  local a
  printf '%s' "${Y}$1 [y/N]: ${RST}" >&2
  read -r a || true
  case "${a:-}" in y | Y | yes | YES) return 0 ;; *) return 1 ;; esac
}

run() { # honours --dry-run for every mutating call
  if [ "$DRY" = 1 ]; then
    printf '%s\n' "${Y}[dry-run]${RST} $*" >&2
    return 0
  fi
  "$@"
}

# --------------------------------------------------------------- git helpers --
need_repo() { git rev-parse --is-inside-work-tree >/dev/null 2>&1 || die "Not inside a Git repository."; }
detached() { ! git symbolic-ref -q HEAD >/dev/null 2>&1; }
branch() { git symbolic-ref --short -q HEAD 2>/dev/null || git rev-parse --short HEAD 2>/dev/null || echo HEAD; }
remote_default() {
  local b r
  b=$(branch)
  r=$(git config --get "branch.${b}.remote" 2>/dev/null || true)
  printf '%s' "${r:-$DEFAULT_REMOTE}"
}
upstream() { git rev-parse --abbrev-ref --symbolic-full-name '@{u}' 2>/dev/null || true; }
ahead() { git rev-list --count "@{u}..HEAD" 2>/dev/null || echo 0; }
behind() { git rev-list --count "HEAD..@{u}" 2>/dev/null || echo 0; }
cnt() { wc -l | tr -d ' '; }
is_protected() { # supports globs such as release/*
  local p rc=1
  set -f
  for p in $PROTECTED_BRANCHES; do
    case "$1" in $p) rc=0; break ;; esac
  done
  set +f
  return $rc
}
last_tag() { git describe --tags --abbrev=0 --match 'v[0-9]*' 2>/dev/null || true; }
slugify() { printf '%s' "$1" | tr '[:upper:]' '[:lower:]' | sed -E 's/[^a-z0-9]+/-/g; s/^-+//; s/-+$//' | cut -c1-40 | sed -E 's/-+$//'; }

open_url() {
  local u="$1"
  if command -v xdg-open >/dev/null 2>&1; then
    xdg-open "$u" >/dev/null 2>&1
  elif command -v open >/dev/null 2>&1; then
    open "$u" >/dev/null 2>&1
  elif command -v start >/dev/null 2>&1; then
    start "" "$u" >/dev/null 2>&1
  else warn "Open: $u"; fi
}

web_url() {
  local r u host path
  r=$(remote_default)
  u=$(git remote get-url "$r" 2>/dev/null) || return 1
  u="${u%.git}"
  case "$u" in
    ssh://*)
      u="${u#ssh://}"
      u="${u#*@}"
      host="${u%%/*}"
      host="${host%%:*}"
      path="${u#*/}"
      printf 'https://%s/%s\n' "$host" "$path"
      ;;
    http://* | https://*) printf '%s\n' "$u" | sed -E 's#//[^@/]*@#//#' ;;
    *@*:*)
      u="${u#*@}"
      host="${u%%:*}"
      path="${u#*:}"
      printf 'https://%s/%s\n' "$host" "$path"
      ;;
    *) printf '%s\n' "$u" ;;
  esac
}

# ------------------------------------------------------------------ safety ---
# Protected branches: --yes alone never unlocks them; --allow-protected does.
guard_protected() { # branch action
  is_protected "$1" || return 0
  if [ "$ALLOW_PROTECTED" = 1 ] || [ "$PROTECT_PUSH" = allow ]; then
    warn "Protected branch '$1' — proceeding ($2)."
    return 0
  fi
  [ "$PROTECT_PUSH" = block ] && blocked "'$1' is protected; $2 blocked (PROTECT_PUSH=block). Use a feature branch: shipgo start <name>"
  if [ "$DRY" = 1 ]; then
    warn "'$1' is protected; a real run would ask for confirmation."
    return 0
  fi
  if [ -t 0 ] && [ "$YES" != 1 ]; then
    confirm "'$1' is a protected branch. $2 anyway?" || return 4
    return 0
  fi
  blocked "'$1' is protected; $2 needs --allow-protected (or run interactively). Prefer: shipgo start <name>"
}
guard_hard() { # destructive ops: never allowed on protected without --allow-protected
  is_protected "$1" || return 0
  [ "$ALLOW_PROTECTED" = 1 ] && {
    warn "Protected branch '$1' — --allow-protected given."
    return 0
  }
  blocked "'$1' is protected; $2 is blocked. Re-run with --allow-protected if you really mean it."
}

backup() { # safety net before anything that rewrites history
  git rev-parse -q --verify HEAD >/dev/null 2>&1 || return 0
  [ "$DRY" = 1 ] && return 0
  local ref
  ref="refs/shipgo/backup/$(branch)/$(date +%Y%m%d-%H%M%S)"
  git update-ref "$ref" HEAD && info "Backup saved: ${ref#refs/shipgo/backup/}  (restore: shipgo backups)"
}

scan_diff() { # git diff args — records file:line only, never the secret itself
  local line file="" ln=0 hit
  local old
  old=$(shopt -p nocasematch)
  shopt -s nocasematch
  while IFS= read -r line; do
    case "$line" in
      "+++ b/"*) file="${line#+++ b/}" ;;
      "+++ "*) file="" ;;
      "@@ "*)
        hit="${line#*+}"
        hit="${hit%% *}"
        ln="${hit%%,*}"
        ln=$((ln - 1))
        ;;
      "+"*)
        ln=$((ln + 1))
        if [[ ${line:1} =~ $SECRET_RE ]]; then FINDINGS+=("$file:$ln (looks like a credential)"); fi
        ;;
    esac
  done < <(git diff -U0 --no-color "$@" 2>/dev/null)
  eval "$old"
}
collect_findings() {
  local f
  while IFS= read -r f; do
    [ -n "$f" ] && FINDINGS+=("$f (sensitive filename)")
  done < <(git diff --name-only --diff-filter=AMR "$@" 2>/dev/null | grep -E "$RISKY_FILE_RE" | grep -vE "$SAFE_FILE_RE")
  scan_diff "$@"
}
gate_scan() { # git diff args
  [ "$SECRET_SCAN" = true ] || return 0
  if [ "$NO_SCAN" = 1 ]; then
    warn "Secret scan skipped (--no-scan)."
    return 0
  fi
  FINDINGS=()
  collect_findings "$@"
  [ "${#FINDINGS[@]}" -eq 0 ] && return 0
  local f items="" first=1
  err "Possible secrets found (${#FINDINGS[@]}):"
  for f in "${FINDINGS[@]}"; do
    err "  $f"
    [ "$first" = 1 ] || items+=","
    first=0
    items+="$(jstr "$f")"
  done
  if [ "$JSON" = 1 ]; then printf '{"ok":false,"error":"secret_scan","code":3,"findings":[%s]}\n' "$items"; fi
  exit 3
}
push_range() { # echo a diff range covering what a push would publish
  local r="$1"
  if [ -n "$(upstream)" ]; then
    echo '@{u}...HEAD'
  elif git rev-parse -q --verify "refs/remotes/$r/$DEFAULT_BASE" >/dev/null 2>&1; then
    echo "$r/$DEFAULT_BASE...HEAD"
  else
    echo "$(git hash-object -t tree /dev/null)..HEAD"
  fi
}

# -------------------------------------------------------------------- status -
cmd_status() {
  need_repo
  local b u a bh top st un ut lt pr dt
  b=$(branch)
  u=$(upstream)
  a=$(ahead)
  bh=$(behind)
  top=$(git rev-parse --show-toplevel)
  st=$(git diff --cached --name-only | cnt)
  un=$(git diff --name-only | cnt)
  ut=$(git ls-files --others --exclude-standard | cnt)
  lt=$(last_tag)
  is_protected "$b" && pr=true || pr=false
  detached && dt=true || dt=false
  if [ "$JSON" = 1 ]; then
    jobj ok true repo "$top" branch "$b" upstream "$u" ahead "$a" behind "$bh" staged "$st" unstaged "$un" untracked "$ut" protected "$pr" detached "$dt" last_tag "$lt"
    return 0
  fi
  title "Status"
  printf '  %-10s %s\n' Repo: "$top"
  printf '  %-10s %s%s\n' Branch: "$b" "$([ "$pr" = true ] && echo "  ${Y}(protected)${RST}")"
  printf '  %-10s %s\n' Upstream: "${u:-none}"
  printf '  %-10s %s\n' Ahead: "$a"
  printf '  %-10s %s\n' Behind: "$bh"
  printf '  %-10s %s\n' Last-tag: "${lt:-none}"
  hr
  git status -sb
}

# ---------------------------------------------------------------------- push -
cmd_push() {
  need_repo
  local b r u a bh
  b=$(branch)
  r=$(remote_default)
  u=$(upstream)
  detached && die "Detached HEAD — switch to a branch first."
  guard_protected "$b" "push" || return $?
  if [ -z "$u" ]; then
    warn "No upstream for '$b'."
    gate_scan "$(push_range "$r")"
    confirm "Push and set upstream to '$r/$b'?" || {
      aborted
      return 4
    }
    run git push -u "$r" "$b" || die "push failed"
    ok "Tracking $r/$b"
    result ok true action push branch "$b" remote "$r" commits 0 upstream_set true dry_run "$([ "$DRY" = 1 ] && echo true || echo false)"
  else
    a=$(ahead)
    bh=$(behind)
    if [ "$a" -eq 0 ]; then
      info "Nothing to push."
      result ok true action push branch "$b" commits 0
      return 0
    fi
    [ "$bh" -gt 0 ] && die "'$b' is $bh commit(s) behind $u. Run: shipgo sync"
    gate_scan "$(push_range "$r")"
    info "Pushing $b -> $u ($a commit(s))"
    run git push || die "push failed"
    ok "Push complete."
    result ok true action push branch "$b" remote "$r" commits "$a" dry_run "$([ "$DRY" = 1 ] && echo true || echo false)"
  fi
}
cmd_up() {
  need_repo
  local b r
  b=$(branch)
  r="${1:-$(remote_default)}"
  detached && die "Detached HEAD."
  guard_protected "$b" "push" || return $?
  gate_scan "$(push_range "$r")"
  info "Setting upstream: $r/$b"
  run git push -u "$r" "$b" || die "push failed"
  ok "Tracking $r/$b"
  result ok true action up branch "$b" remote "$r"
}
cmd_all() {
  need_repo
  local r="${1:-$(remote_default)}"
  info "Push all branches to '$r'"
  run git push --all "$r" || die "push failed"
  ok Done.
  result ok true action all remote "$r"
}
cmd_tags() {
  need_repo
  local r="${1:-$(remote_default)}"
  info "Push tags to '$r'"
  run git push --tags "$r" || die "push failed"
  ok Done.
  result ok true action tags remote "$r"
}
cmd_force() {
  need_repo
  local b u
  b=$(branch)
  u=$(upstream)
  detached && die "Detached HEAD."
  guard_hard "$b" "force push"
  [ -z "$u" ] && die "No upstream for '$b'. Use: shipgo up"
  gate_scan "$(push_range "$(remote_default)")"
  warn "Force push rewrites '$b' on the remote (using --force-with-lease)."
  if [ "$CONFIRM_FORCE" = true ]; then
    confirm "Use --force-with-lease?" || {
      aborted
      return 4
    }
  fi
  backup
  run git push --force-with-lease || die "force push failed (remote changed? run: shipgo fetch)"
  ok "Force-pushed."
  result ok true action force branch "$b"
}
cmd_dry() {
  need_repo
  info "Dry run."
  git push --dry-run "$@" || die "dry run failed"
  ok Done.
}
cmd_del() {
  need_repo
  local b="${1:-}" r
  r=$(remote_default)
  if [ -z "$b" ]; then
    [ -t 0 ] || usage_err "Usage: shipgo del <branch>"
    git branch -r
    read -r -p "Remote branch: " b
  fi
  [ -z "$b" ] && die "No branch."
  b="${b#"$r"/}"
  guard_hard "$b" "remote delete"
  confirm "Delete '$b' on $r?" || {
    aborted
    return 4
  }
  run git push "$r" --delete "$b" || die "delete failed"
  ok "Deleted $b."
  result ok true action del branch "$b" remote "$r"
}
cmd_remote() {
  need_repo
  local r="${1:-$(remote_default)}" s="${2:-$(branch)}" d="${3:-}"
  [ -z "$d" ] && d="$s"
  guard_protected "$d" "push" || return $?
  gate_scan "$(push_range "$r")"
  info "Push $s -> $r/$d"
  run git push "$r" "$s:$d" || die "push failed"
  ok Done.
  result ok true action remote source "$s" dest "$d" remote "$r"
}

# ------------------------------------------------------- undo and recovery ---
cmd_undo() {
  need_repo
  git rev-parse -q --verify HEAD~1 >/dev/null 2>&1 || die "Nothing to undo (no parent commit)."
  local u a
  u=$(upstream)
  a=$(ahead)
  if [ -n "$u" ] && [ "$a" -eq 0 ]; then warn "That commit is already on $u; undo is local only."; fi
  warn "git reset --soft HEAD~1 (changes stay staged)"
  confirm "Undo last commit?" || {
    aborted
    return 4
  }
  backup
  run git reset --soft HEAD~1 || die "reset failed"
  ok "Undone. Changes are staged."
  result ok true action undo
}
cmd_recover() {
  need_repo
  local n="${1:-}" sha name gd sh when what num
  if [ -z "$n" ]; then
    title "Recent HEAD positions (reflog)"
    git reflog -n 20 --format='%gd|%h|%cr|%gs' | while IFS='|' read -r gd sh when what; do
      num="${gd#*@\{}"
      num="${num%\}}"
      printf '  %3s  %s  %-16s %s\n' "$num" "$sh" "$when" "$what"
    done
    info "Recover one safely (creates a branch, changes nothing else): shipgo recover <number>"
    return 0
  fi
  [[ $n =~ ^[0-9]+$ ]] || usage_err "Usage: shipgo recover [number]"
  sha=$(git rev-parse -q --verify "HEAD@{$n}") || die "No reflog entry $n."
  name="shipgo-recover/${sha:0:7}"
  git show-ref --verify --quiet "refs/heads/$name" && name="$name-$(date +%H%M%S)"
  run git branch "$name" "$sha" || die "could not create branch"
  ok "Created branch '$name' at ${sha:0:7}. Inspect it with: git switch $name"
  result ok true action recover branch "$name" commit "${sha:0:7}"
}
cmd_backups() {
  need_repo
  local i=0 ref sh when subj
  title "shipgo backups"
  git for-each-ref --sort=-creatordate --format='%(refname)|%(objectname:short)|%(creatordate:relative)|%(subject)' refs/shipgo/backup/ | while IFS='|' read -r ref sh when subj; do
    i=$((i + 1))
    printf '  %2d) %s  %s  %-14s %s\n' "$i" "$sh" "${ref#refs/shipgo/backup/}" "($when)" "$subj"
  done
  info "Restore into a new branch: shipgo restore <number>"
}
cmd_restore() {
  need_repo
  local n="${1:-}" line ref sha name
  [[ $n =~ ^[1-9][0-9]*$ ]] || usage_err "Usage: shipgo restore <number from 'shipgo backups'>"
  line=$(git for-each-ref --sort=-creatordate --format='%(refname)|%(objectname)' refs/shipgo/backup/ | sed -n "${n}p")
  [ -z "$line" ] && die "No backup #$n."
  ref="${line%%|*}"
  sha="${line##*|}"
  name="shipgo-restore/$(date +%Y%m%d-%H%M%S)"
  run git branch "$name" "$sha" || die "could not create branch"
  ok "Created '$name' from ${ref#refs/shipgo/backup/}. Inspect: git switch $name"
  result ok true action restore branch "$name"
}

# --------------------------------------------------------------------- sync --
cmd_sync() {
  need_repo
  info "Fetch"
  run git fetch --all --prune || die "fetch failed"
  if [ -n "$(upstream)" ]; then
    backup
    info "Pull --rebase --autostash"
    run git pull --rebase --autostash || die "pull failed. Resolve conflicts, then: git rebase --continue (or git rebase --abort)"
  else
    info "No upstream yet; skipping pull."
  fi
  cmd_push
}
cmd_pull() {
  need_repo
  [ -n "$(upstream)" ] || die "No upstream. Use: shipgo up"
  backup
  info "Pull --rebase --autostash"
  run git pull --rebase --autostash || die "pull failed. Resolve conflicts, then: git rebase --continue (or git rebase --abort)"
  ok Done.
  result ok true action pull
}
cmd_fetch() {
  need_repo
  if [ -n "${1:-}" ]; then run git fetch --prune "$1" || die "fetch failed"; else run git fetch --all --prune || die "fetch failed"; fi
  ok Done.
  result ok true action fetch
}
cmd_prune() {
  need_repo
  run git fetch --prune --all || die "prune failed"
  ok Done.
}
cmd_amend() {
  need_repo
  local b u a pushed=0 msg=""
  b=$(branch)
  u=$(upstream)
  [ "${1:-}" = "-m" ] && msg="${2:-}"
  guard_hard "$b" "amend"
  git rev-parse -q --verify HEAD >/dev/null 2>&1 || die "No commit to amend."
  a=$(ahead)
  if [ -n "$u" ] && [ "$a" -eq 0 ]; then
    pushed=1
    warn "HEAD is already on $u; amending requires a force push."
    confirm "Continue (will force-push with lease)?" || {
      aborted
      return 4
    }
  fi
  gate_scan --cached
  backup
  if [ -n "$msg" ]; then run git commit --amend -m "$msg" || die "amend failed"; else run git commit --amend --no-edit || die "amend failed"; fi
  if [ "$pushed" = 1 ]; then
    run git push --force-with-lease || die "push failed"
    ok "Amended and force-pushed."
  else ok "Amended locally."; fi
  result ok true action amend pushed "$([ "$pushed" = 1 ] && echo true || echo false)"
}
cmd_cleanup() {
  need_repo
  local base="$DEFAULT_BASE" gone=0 cur x n=0
  while [ $# -gt 0 ]; do
    case "$1" in
      --gone) gone=1 ;;
      *) base="$1" ;;
    esac
    shift
  done
  git show-ref --verify --quiet "refs/heads/$base" || base="master"
  git show-ref --verify --quiet "refs/heads/$base" || die "Base branch not found."
  cur=$(branch)
  title "Delete branches merged into $base"
  while IFS= read -r x; do
    [ -z "$x" ] && continue
    [ "$x" = "$cur" ] && continue
    [ "$x" = "$base" ] && continue
    is_protected "$x" && continue
    run git branch -d "$x" && n=$((n + 1))
  done < <(git branch --merged "$base" --format='%(refname:short)')
  if [ "$gone" = 1 ]; then
    while IFS= read -r x; do
      [ -z "$x" ] && continue
      [ "$x" = "$cur" ] && continue
      is_protected "$x" && continue
      confirm "Delete '$x' (upstream is gone; may be squash-merged)?" && run git branch -D "$x" && n=$((n + 1))
    done < <(git for-each-ref --format='%(refname:short) %(upstream:track)' refs/heads | awk '$2=="[gone]"{print $1}')
  fi
  ok "Removed $n branch(es)."
  result ok true action cleanup count "$n"
}

# --------------------------------------------------------------- smart commit -
infer_type() {
  local files f b all_docs=1 all_test=1 all_ci=1 all_build=1
  files=$(git diff --cached --name-only)
  [ -z "$files" ] && {
    echo chore
    return
  }
  while IFS= read -r f; do
    case "$f" in .github/* | .gitlab-ci* | .circleci/*) ;; *) all_ci=0 ;; esac
    case "$f" in Makefile* | Dockerfile* | package.json | package-lock.json | go.mod | go.sum | Cargo.* | requirements*.txt | pyproject.toml) ;; *) all_build=0 ;; esac
    case "$f" in test/* | tests/* | spec/* | *_test.* | *.test.* | *.spec.*) ;; *) all_test=0 ;; esac
    case "$f" in *.md | *.rst | *.adoc | docs/* | doc/* | README* | LICENSE* | CHANGELOG*) ;; *) all_docs=0 ;; esac
  done <<<"$files"
  [ "$all_ci" = 1 ] && {
    echo ci
    return
  }
  [ "$all_build" = 1 ] && {
    echo build
    return
  }
  [ "$all_test" = 1 ] && {
    echo test
    return
  }
  [ "$all_docs" = 1 ] && {
    echo docs
    return
  }
  b=$(branch)
  case "$b" in
    feat/* | feature/*)
      echo feat
      return
      ;;
    fix/* | bugfix/* | hotfix/*)
      echo fix
      return
      ;;
    docs/*)
      echo docs
      return
      ;;
    refactor/*)
      echo refactor
      return
      ;;
    perf/*)
      echo perf
      return
      ;;
    test/*)
      echo test
      return
      ;;
    chore/*)
      echo chore
      return
      ;;
  esac
  [ -n "$(git diff --cached --name-only --diff-filter=A)" ] && {
    echo feat
    return
  }
  echo chore
}
infer_scope() {
  local files tot withdir tops
  files=$(git diff --cached --name-only)
  tot=$(printf '%s\n' "$files" | cnt)
  withdir=$(printf '%s\n' "$files" | grep -c '/')
  [ "$withdir" -eq "$tot" ] || return 0
  tops=$(printf '%s\n' "$files" | awk -F/ '{print $1}' | sort -u)
  [ "$(printf '%s\n' "$tops" | cnt)" -eq 1 ] || return 0
  case "$tops" in src | lib | app | pkg | cmd | internal | .* | docs | doc | test | tests | spec) return 0 ;; esac
  [[ $tops =~ ^[a-z0-9][a-z0-9._-]*$ ]] && printf '%s' "$tops"
  return 0
}
infer_summary() {
  local n st f
  n=$(git diff --cached --name-only | cnt)
  if [ "$n" -eq 1 ]; then
    st=$(git diff --cached --name-status | cut -c1)
    f=$(git diff --cached --name-status | awk -F'\t' '{print $NF}')
    f=$(basename "$f")
    case "$st" in A) echo "add $f" ;; D) echo "remove $f" ;; R) echo "rename $f" ;; *) echo "update $f" ;; esac
  else
    if [ -z "$(git diff --cached --name-status | grep -v '^A')" ]; then echo "add $n files"; else echo "update $n files"; fi
  fi
}
cmd_commit() {
  need_repo
  local msg="" type="" scope="" stage="" brk="" b suggestion ans summary
  while [ $# -gt 0 ]; do
    case "$1" in
      -m | --message)
        [ $# -ge 2 ] || usage_err "-m needs a message"
        msg="$2"
        shift
        ;;
      -t | --type)
        [ $# -ge 2 ] || usage_err "-t needs a type"
        type="$2"
        shift
        ;;
      -s | --scope)
        [ $# -ge 2 ] || usage_err "-s needs a scope"
        scope="$2"
        shift
        ;;
      -a | --all) stage="u" ;;
      -A | --all-files) stage="A" ;;
      --breaking) brk="!" ;;
      *) usage_err "Unknown option: $1 (usage: shipgo commit [-m msg] [-t type] [-s scope] [-a|-A] [--breaking])" ;;
    esac
    shift
  done
  b=$(branch)
  detached && die "Detached HEAD — switch to a branch first."
  identity_guard
  case "$stage" in
    u) run git add -u ;;
    A) run git add -A ;;
  esac
  if [ "$DRY" = 0 ] && git diff --cached --quiet; then
    die "Nothing staged. Stage files (git add) or use: shipgo commit -a  (tracked)  |  -A  (everything)"
  fi
  if ! gate_scan --cached; then
    return 3
  fi
  if [ -z "$msg" ]; then
    [ -n "$type" ] || type=$(infer_type)
    [ -n "$scope" ] || scope=$(infer_scope)
    summary=$(infer_summary)
    suggestion="${type}${scope:+($scope)}${brk}: ${summary}"
    if [ -t 0 ] && [ "$YES" != 1 ] && [ "$JSON" = 0 ]; then
      printf '%s\n' "${C}Suggested:${RST} $suggestion" >&2
      printf '%s' "Press Enter to accept, or type your own message: " >&2
      read -r ans || true
      msg="${ans:-$suggestion}"
    elif [ "$YES" = 1 ]; then
      msg="$suggestion"
      info "Using generated message: $msg"
    else
      die "No message. Pass -m \"type: summary\" (suggestion: $suggestion)"
    fi
  fi
  if ! [[ $msg =~ $CC_RE ]]; then
    if [ "$STRICT_COMMITS" = true ]; then die_c 3 "Message is not a Conventional Commit: '$msg' (e.g. feat(api): add login)"; fi
    warn "Not a Conventional Commit: '$msg' (releases & changelog work best with: type(scope): summary)"
  fi
  if is_protected "$b" && [ "$AUTO_BRANCH" = true ]; then
    local t="chore" nb
    if [[ $msg =~ $CC_RE ]]; then t="${BASH_REMATCH[1]}"; fi
    nb="$t/$(slugify "${msg#*: }")"
    warn "You are committing on protected branch '$b'."
    if [ "$DRY" = 1 ] || confirm "Create branch '$nb' and commit there instead?"; then
      run git checkout -b "$nb" || die "could not create branch $nb"
      b="$nb"
    else
      guard_protected "$b" "commit" || return $?
    fi
  fi
  run git commit -m "$msg" || die "commit failed (a hook may have rejected it)"
  ok "Committed on '$b': $msg"
  result ok true action commit branch "$b" message "$msg" sha "$(git rev-parse --short HEAD 2>/dev/null)"
}
cmd_start() {
  need_repo
  local name="${1:-}" type="${2:-feat}" slug br r
  [ -z "$name" ] && usage_err "Usage: shipgo start <name> [feat|fix|docs|refactor|perf|test|build|ci|chore|hotfix]"
  case "$type" in feat | fix | docs | refactor | perf | test | build | ci | chore | hotfix) ;; *) usage_err "Unknown type '$type'" ;; esac
  slug=$(slugify "$name")
  [ -z "$slug" ] && usage_err "Name must contain letters or digits."
  br="$type/$slug"
  r=$(remote_default)
  git show-ref --verify --quiet "refs/heads/$br" && die "Branch '$br' already exists."
  info "Fetching $r/$DEFAULT_BASE"
  run git fetch "$r" "$DEFAULT_BASE" >/dev/null 2>&1 || warn "Could not fetch; branching from local state."
  if git rev-parse -q --verify "refs/remotes/$r/$DEFAULT_BASE" >/dev/null 2>&1; then
    run git checkout -b "$br" --no-track "$r/$DEFAULT_BASE" || die "checkout failed (stash or commit your changes first)"
  else
    run git checkout -b "$br" || die "checkout failed"
  fi
  ok "On new branch '$br'."
  result ok true action start branch "$br"
}
cmd_wip() {
  need_repo
  local b
  b=$(branch)
  detached && die "Detached HEAD."
  info "WIP commit"
  run git add -A
  if ! gate_scan --cached; then return 3; fi
  # note: hooks are NOT skipped
  run git commit -m "chore(wip): $(date '+%Y-%m-%d %H:%M:%S')" || warn "Nothing to commit"
  guard_hard "$b" "wip push"
  cmd_push
}
cmd_scan() {
  need_repo
  local mode="--cached" label="staged changes" r f items="" first=1
  case "${1:-}" in
    --all)
      mode="HEAD"
      label="working tree vs HEAD"
      ;;
    --push)
      r=$(remote_default)
      mode=$(push_range "$r")
      label="commits that a push would publish"
      ;;
    --range)
      [ -n "${2:-}" ] || usage_err "--range needs A...B"
      mode="$2"
      label="range $2"
      ;;
    "") ;;
    *) usage_err "Usage: shipgo scan [--all|--push|--range A...B]" ;;
  esac
  FINDINGS=()
  collect_findings "$mode"
  for f in ${FINDINGS[@]+"${FINDINGS[@]}"}; do
    [ "$first" = 1 ] || items+=","
    first=0
    items+="$(jstr "$f")"
  done
  if [ "${#FINDINGS[@]}" -eq 0 ]; then
    ok "No secrets found in $label."
    [ "$JSON" = 1 ] && printf '{"ok":true,"action":"scan","findings":0,"items":[]}\n'
    return 0
  fi
  err "${#FINDINGS[@]} possible secret(s) in $label:"
  for f in "${FINDINGS[@]}"; do err "  $f"; done
  [ "$JSON" = 1 ] && printf '{"ok":false,"action":"scan","error":"secret_scan","code":3,"findings":%s,"items":[%s]}\n' "${#FINDINGS[@]}" "$items"
  return 3
}

# ---------------------------------------------------------- tags & releases --
cmd_tag() {
  need_repo
  local n="${1:-}" m="${2:-}" r
  [ -z "$n" ] && usage_err "Usage: shipgo tag <name> [message]"
  r=$(remote_default)
  run git tag -a "$n" -m "${m:-Release $n}" || die "tag failed"
  run git push "$r" "$n" || die "push failed"
  ok "Pushed tag $n."
  result ok true action tag tag "$n" remote "$r"
}
cmd_tag_list() {
  need_repo
  if [ "$JSON" = 1 ]; then
    local items="" t first=1
    while IFS= read -r t; do
      [ -z "$t" ] && continue
      [ "$first" = 1 ] || items+=","
      first=0
      items+="$(jstr "$t")"
    done < <(git tag --sort=-v:refname | head -50)
    printf '{"ok":true,"tags":[%s]}\n' "$items"
  else git tag --sort=-v:refname | head -50; fi
}
cmd_tag_del() {
  need_repo
  local n="${1:-}" r
  [ -z "$n" ] && usage_err "Usage: shipgo tag-del <name>"
  r=$(remote_default)
  confirm "Delete tag '$n' locally and on $r?" || {
    aborted
    return 4
  }
  run git tag -d "$n" 2>/dev/null || warn "Local tag missing"
  if run git push "$r" ":refs/tags/$n" 2>/dev/null; then ok "Remote deleted"; else warn "Remote tag missing"; fi
  result ok true action tag_del tag "$n"
}
changelog_body() { # range
  local range="$1" h s t scope bang msg line feat="" fix="" perf="" docs="" other="" brk="" bc
  while IFS=$'\t' read -r h s; do
    [ -z "$h" ] && continue
    case "$s" in "chore(release):"*) continue ;; esac
    bang=""
    if [[ $s =~ $CC_RE ]]; then
      t="${BASH_REMATCH[1]}"
      scope="${BASH_REMATCH[3]}"
      bang="${BASH_REMATCH[4]}"
      msg="${BASH_REMATCH[5]}"
      line="- ${scope:+**$scope:** }$msg ($h)"
    else
      t=other
      line="- $s ($h)"
    fi
    [ -n "$bang" ] && brk+="$line"$'\n'
    case "$t" in
      feat) feat+="$line"$'\n' ;;
      fix) fix+="$line"$'\n' ;;
      perf) perf+="$line"$'\n' ;;
      docs) docs+="$line"$'\n' ;;
      *) other+="$line"$'\n' ;;
    esac
  done < <(git log --no-merges --format='%h%x09%s' "$range" 2>/dev/null)
  bc=$(git log --no-merges --grep='^BREAKING CHANGE' --format='- %s (%h)' "$range" 2>/dev/null)
  [ -n "$bc" ] && brk+="$bc"$'\n'
  [ -n "$brk" ] && printf '### Breaking changes\n%s\n' "$brk"
  [ -n "$feat" ] && printf '### Features\n%s\n' "$feat"
  [ -n "$fix" ] && printf '### Fixes\n%s\n' "$fix"
  [ -n "$perf" ] && printf '### Performance\n%s\n' "$perf"
  [ -n "$docs" ] && printf '### Documentation\n%s\n' "$docs"
  [ -n "$other" ] && printf '### Other\n%s\n' "$other"
  return 0
}
update_changelog() { # file tag notes-file
  local f="$1" tag="$2" notes="$3" tmp n
  tmp=$(mktemp)
  n=$(grep -n -m1 '^## ' "$f" 2>/dev/null | cut -d: -f1)
  {
    if [ -f "$f" ]; then
      if [ -n "$n" ]; then head -n $((n - 1)) "$f"; else
        cat "$f"
        echo
      fi
    else printf '# Changelog\n\n'; fi
    printf '## %s - %s\n\n' "$tag" "$(date +%Y-%m-%d)"
    cat "$notes"
    echo
    [ -n "$n" ] && tail -n +"$n" "$f"
  } >"$tmp"
  mv "$tmp" "$f"
}
range_since() { if [ -n "$1" ]; then echo "$1..HEAD"; else echo HEAD; fi; }
cmd_changelog() {
  need_repo
  local from="${1:-$(last_tag)}" to="${2:-HEAD}" range body
  if [ -n "$from" ]; then range="$from..$to"; else range="$to"; fi
  body=$(changelog_body "$range")
  [ -z "$body" ] && body="_No changes._"
  if [ "$JSON" = 1 ]; then
    printf '{"ok":true,"action":"changelog","from":%s,"to":%s,"markdown":%s}\n' "$(jstr "$from")" "$(jstr "$to")" "$(jstr "$body")"
  else
    printf '## %s - %s\n\n%s\n' "$([ "$to" = HEAD ] && echo Unreleased || echo "$to")" "$(date +%Y-%m-%d)" "$body"
  fi
}
suggest_bump() { # last tag -> major|minor|patch
  local range subjects
  range=$(range_since "$1")
  subjects=$(git log --no-merges --format='%s%n%b' "$range" 2>/dev/null)
  if printf '%s\n' "$subjects" | grep -Eq '^[a-z]+(\([^)]*\))?!:|^BREAKING CHANGE'; then
    echo major
  elif printf '%s\n' "$subjects" | grep -Eq '^feat(\(|:|!)'; then
    echo minor
  else echo patch; fi
}
bump_version() { # last kind
  local last="${1:-v0.0.0}" kind="$2" M m p
  [ -z "$last" ] && last="v0.0.0"
  if [[ $last =~ ^v?([0-9]+)\.([0-9]+)\.([0-9]+) ]]; then
    M="${BASH_REMATCH[1]}"
    m="${BASH_REMATCH[2]}"
    p="${BASH_REMATCH[3]}"
  else
    M=0
    m=0
    p=0
  fi
  case "$kind" in
    major)
      M=$((M + 1))
      m=0
      p=0
      ;;
    minor)
      m=$((m + 1))
      p=0
      ;;
    *) p=$((p + 1)) ;;
  esac
  echo "v$M.$m.$p"
}
resolve_version() { # want last
  local want="$1" last="$2"
  [ "$want" = auto ] && want=$(suggest_bump "$last")
  case "$want" in
    major | minor | patch) bump_version "$last" "$want" ;;
    [0-9]*) echo "v$want" ;;
    *) echo "$want" ;;
  esac
}
cmd_next_version() {
  need_repo
  local last kind
  last=$(last_tag)
  kind=$(suggest_bump "$last")
  if [ "$JSON" = 1 ]; then jobj ok true action next_version last "$last" bump "$kind" next "$(bump_version "$last" "$kind")"; else echo "$(bump_version "$last" "$kind")  ($kind bump from ${last:-no previous tag})"; fi
}
cmd_release() {
  need_repo
  local ver="" notes_file="" no_gh=0 no_cl=0 force_cl=0 title="" ghargs=() last tag b r u tmp url=""
  while [ $# -gt 0 ]; do
    case "$1" in
      --draft) ghargs+=(--draft) ;;
      --prerelease) ghargs+=(--prerelease) ;;
      --no-gh) no_gh=1 ;;
      --no-changelog) no_cl=1 ;;
      --changelog) force_cl=1 ;;
      --notes-file)
        [ $# -ge 2 ] || usage_err "--notes-file needs a path"
        notes_file="$2"
        shift
        ;;
      --title)
        [ $# -ge 2 ] || usage_err "--title needs a value"
        title="$2"
        shift
        ;;
      -*) usage_err "Unknown option: $1" ;;
      *) ver="$1" ;;
    esac
    shift
  done
  [ -z "$ver" ] && usage_err "Usage: shipgo release <vX.Y.Z|major|minor|patch|auto> [--draft] [--prerelease] [--notes-file F] [--title T] [--no-gh] [--no-changelog|--changelog]"
  last=$(last_tag)
  tag=$(resolve_version "$ver" "$last")
  [[ $tag =~ $SEMVER_RE ]] || usage_err "Invalid version '$tag' (expected vX.Y.Z)"
  git rev-parse -q --verify "refs/tags/$tag" >/dev/null 2>&1 && die "Tag $tag already exists."
  [ -n "$(git status --porcelain --untracked-files=no)" ] && blocked "Working tree has uncommitted changes. Commit or stash first."
  b=$(branch)
  r=$(remote_default)
  u=$(upstream)
  if [ "$b" != "$DEFAULT_BASE" ]; then
    warn "Releasing from '$b' (base branch is '$DEFAULT_BASE')."
    confirm "Continue?" || {
      aborted
      return 4
    }
  fi
  if [ -n "$u" ]; then
    [ "$(ahead)" -gt 0 ] && die "'$b' has unpushed commits. Run: shipgo push"
    [ "$(behind)" -gt 0 ] && die "'$b' is behind $u. Run: shipgo sync"
  fi
  tmp=$(mktemp)
  if [ -n "$notes_file" ]; then cp "$notes_file" "$tmp" || die "Cannot read $notes_file"; else changelog_body "$(range_since "$last")" >"$tmp"; fi
  [ -s "$tmp" ] || echo "Release $tag" >"$tmp"
  info "Release $tag (previous: ${last:-none})"
  if [ "$JSON" = 0 ]; then
    hr
    cat "$tmp"
    hr
  fi
  confirm "Create tag $tag, push to $r$([ "$no_gh" = 0 ] && command -v gh >/dev/null 2>&1 && echo ' and publish a GitHub release')?" || {
    rm -f "$tmp"
    aborted
    return 4
  }
  if [ "$no_cl" = 0 ] && [ -n "$CHANGELOG_FILE" ] && { [ -f "$CHANGELOG_FILE" ] || [ "$force_cl" = 1 ]; }; then
    guard_protected "$b" "push the release commit" || {
      rm -f "$tmp"
      return $?
    }
    if [ "$DRY" = 1 ]; then info "[dry-run] would add $tag to $CHANGELOG_FILE and commit"; else
      update_changelog "$CHANGELOG_FILE" "$tag" "$tmp"
      git add -- "$CHANGELOG_FILE" && git commit -q -m "chore(release): $tag" || die "could not commit $CHANGELOG_FILE"
      if [ -n "$u" ]; then run git push || die "could not push the changelog commit"; fi
      ok "Updated $CHANGELOG_FILE"
    fi
  fi
  run git tag -a "$tag" -F "$tmp" || {
    rm -f "$tmp"
    die "tag failed"
  }
  if ! run git push "$r" "refs/tags/$tag"; then
    run git tag -d "$tag" >/dev/null 2>&1
    rm -f "$tmp"
    die "Push failed; local tag removed."
  fi
  ok "Pushed tag $tag."
  if [ "$no_gh" = 0 ] && command -v gh >/dev/null 2>&1 && [[ "$(web_url 2>/dev/null)" == *github* ]]; then
    url=$(run gh release create "$tag" --title "${title:-$tag}" --notes-file "$tmp" --verify-tag ${ghargs[@]+"${ghargs[@]}"}) || warn "gh release failed; the tag is pushed. Retry: gh release create $tag"
    [ -n "$url" ] && ok "Release: $url"
  else
    info "Skipped GitHub release (gh missing, --no-gh, or non-GitHub remote)."
  fi
  rm -f "$tmp"
  result ok true action release tag "$tag" previous "$last" url "$url"
}

# ------------------------------------------------------------------- PR / MR -
pr_web() { if [ -t 1 ] && [ "$JSON" = 0 ]; then echo --web; fi; }
cmd_pr() {
  need_repo
  command -v gh >/dev/null || die "gh not installed"
  local t="" draft=() w b
  b=$(branch)
  is_protected "$b" && blocked "Can't open a PR from protected branch '$b'. Create a branch: shipgo start <name>"
  [ "${1:-}" = "--draft" ] && {
    draft=(--draft)
    shift
  }
  t="${1:-}"
  cmd_push || return $?
  w=$(pr_web)
  if [ -n "$t" ]; then
    run gh pr create --title "$t" --body "" ${draft[@]+"${draft[@]}"} ${w:+"$w"}
  else run gh pr create --fill ${draft[@]+"${draft[@]}"} ${w:+"$w"}; fi
}
cmd_draft_pr() { cmd_pr --draft "$@"; }
cmd_mr() {
  need_repo
  command -v glab >/dev/null || die "glab not installed"
  local t="${1:-}" w
  cmd_push || return $?
  w=$(pr_web)
  if [ -n "$t" ]; then run glab mr create --title "$t" ${w:+"$w"}; else run glab mr create --fill ${w:+"$w"}; fi
}

# --------------------------------------------------------------------- info --
cmd_info() {
  need_repo
  title Remotes
  git remote -v
  echo
  title Branches
  git branch -vv
  echo
  title Status
  git status -sb
}
cmd_log() {
  need_repo
  git log --oneline --graph --decorate -n "${1:-15}"
}
cmd_branches() {
  need_repo
  title Local
  git branch -vv
  title Remote
  git branch -r
}
cmd_ahead() {
  need_repo
  echo "$(ahead) commit(s) ahead"
}
cmd_behind() {
  need_repo
  echo "$(behind) commit(s) behind"
}
cmd_whoami() {
  local n e
  n=$(git config --get user.name || echo "NOT SET")
  e=$(git config --get user.email || echo "NOT SET")
  if [ "$JSON" = 1 ]; then
    jobj ok true name "$n" email "$e" signing "$(git config --get commit.gpgsign || echo false)"
  else
    echo "user.name:  $n"
    echo "user.email: $e"
    echo "signing:    $(git config --get commit.gpgsign || echo false)"
    echo "editor:     $(git config --get core.editor || echo default)"
  fi
}
cmd_doctor() {
  local gv ghv glv ssh nm em hooks rem="" tl="" fail=0
  gv=$(git --version 2>/dev/null || echo MISSING)
  ghv=$(gh --version 2>/dev/null | head -1)
  glv=$(glab --version 2>/dev/null | head -1)
  [ -f ~/.ssh/id_ed25519.pub ] || [ -f ~/.ssh/id_rsa.pub ] && ssh=present || ssh=missing
  nm=$(git config --get user.name || echo "NOT SET")
  em=$(git config --get user.email || echo "NOT SET")
  hooks=$(git config --get core.hooksPath 2>/dev/null || echo default)
  [ "$gv" = MISSING ] && fail=1
  if git rev-parse --is-inside-work-tree >/dev/null 2>&1; then
    rem=$(git remote get-url "$(remote_default)" 2>/dev/null || echo none)
    tl=$(git rev-parse --show-toplevel)
  fi
  if [ "$JSON" = 1 ]; then
    jobj ok "$([ $fail = 0 ] && echo true || echo false)" version "$VERSION" git "$gv" gh "${ghv:-missing}" glab "${glv:-missing}" ssh_key "$ssh" user "$nm" email "$em" hooks_path "$hooks" repo "$tl" remote "$rem" config "$CONFIG_FILE"
    return $fail
  fi
  title "Health"
  printf '  %-10s %s\n' git "$gv"
  printf '  %-10s %s\n' gh "${ghv:-MISSING (needed for pr/release)}"
  printf '  %-10s %s\n' glab "${glv:-MISSING (optional, for mr)}"
  printf '  %-10s %s\n' ssh "$ssh"
  printf '  %-10s %s <%s>\n' user "$nm" "$em"
  printf '  %-10s %s\n' hooks "$hooks"
  printf '  %-10s %s\n' config "$CONFIG_FILE$([ -f "$CONFIG_FILE" ] || echo ' (not created; run: shipgo init-config)')"
  [ -n "$tl" ] && {
    printf '  %-10s %s\n' repo "$tl"
    printf '  %-10s %s\n' remote "$rem"
  }
  return $fail
}
cmd_ping() {
  need_repo
  local r
  r=$(remote_default)
  git remote get-url "$r" >/dev/null 2>&1 || die "No remote '$r'."
  info "Testing $r"
  if git ls-remote --heads "$r" >/dev/null 2>&1; then
    ok Reachable
    result ok true action ping remote "$r" reachable true
  else
    warn Unreachable
    result ok false action ping remote "$r" reachable false
    return 1
  fi
}
cmd_open() {
  need_repo
  local u
  u=$(web_url) || die "No remote."
  if [ "$JSON" = 1 ]; then jobj ok true url "$u"; else open_url "$u"; fi
}
cmd_compare() {
  need_repo
  local base="${1:-$DEFAULT_BASE}" u br url
  u=$(web_url) || die "No remote."
  br=$(branch)
  case "$u" in
    *gitlab*) url="$u/-/merge_requests/new?merge_request[source_branch]=$br&merge_request[target_branch]=$base" ;;
    *) url="$u/compare/$base...$br?expand=1" ;;
  esac
  if [ "$JSON" = 1 ]; then jobj ok true url "$url"; else open_url "$url"; fi
}

# ------------------------------------------------------------------- config --
cmd_config() {
  local k="${1:-}" v="${2:-}" tmp key
  if [ -z "$k" ]; then
    title Config
    for key in $CONFIG_KEYS; do printf '  %-20s = %s\n' "$key" "${!key}"; done
    echo "  File: $CONFIG_FILE"
    return 0
  fi
  case " $CONFIG_KEYS " in *" $k "*) ;; *) usage_err "Unknown key '$k'. Valid: $CONFIG_KEYS" ;; esac
  if [ -z "$v" ]; then
    echo "${!k}"
    return 0
  fi
  case "$v" in *[\"\\\$\`]* | *$'\n'*) usage_err "Value may not contain quotes, backslashes, \$, backticks or newlines." ;; esac
  case "$k" in
    PROTECT_PUSH) case "$v" in confirm | block | allow) ;; *) usage_err "PROTECT_PUSH must be confirm, block or allow" ;; esac ;;
    MERGE_METHOD) case "$v" in squash | merge | rebase) ;; *) usage_err "MERGE_METHOD must be squash, merge or rebase" ;; esac ;;
    CONFIRM_FORCE | SECRET_SCAN | AUTO_BRANCH | STRICT_COMMITS | REQUIRE_SIGNING) case "$v" in true | false) ;; *) usage_err "$k must be true or false" ;; esac ;;
  esac
  [ -f "$CONFIG_FILE" ] || echo "# shipgo config" >"$CONFIG_FILE"
  tmp=$(mktemp)
  grep -v "^${k}=" "$CONFIG_FILE" >"$tmp" || true
  printf '%s="%s"\n' "$k" "$v" >>"$tmp"
  mv "$tmp" "$CONFIG_FILE"
  ok "Set $k = $v"
}
cmd_init_config() {
  if [ -f "$CONFIG_FILE" ]; then confirm "$CONFIG_FILE exists. Overwrite?" || {
    aborted
    return 4
  }; fi
  cat >"$CONFIG_FILE" <<'EOF'
# shipgo config — plain KEY="value" lines (never executed)
DEFAULT_REMOTE="origin"
DEFAULT_BASE="main"
PROTECTED_BRANCHES="main master develop"
PROTECT_PUSH="confirm"
CONFIRM_FORCE=true
SECRET_SCAN=true
AUTO_BRANCH=true
STRICT_COMMITS=false
EOF
  ok "Wrote $CONFIG_FILE"
}
cmd_stash() {
  need_repo
  run git stash push -u -m "shipgo $(date +%s)"
  ok Stashed.
}
cmd_stash_pop() {
  need_repo
  run git stash pop
  ok Popped.
}
cmd_init() {
  local d="${1:-.}"
  mkdir -p "$d" || die "Cannot create $d"
  cd "$d" || die "Cannot enter $d"
  git init -b main >/dev/null 2>&1 || git init >/dev/null
  git commit --allow-empty -m "chore: initial commit" >/dev/null
  ok "Initialized $d"
}
cmd_clone() {
  local u="${1:-}" d="${2:-}"
  [ -z "$u" ] && usage_err "Usage: shipgo clone <url> [dir]"
  if [ -n "$d" ]; then run git clone "$u" "$d"; else run git clone "$u"; fi || die "clone failed"
  ok Cloned.
}

# --------------------------------------------------------------------- menu --
pause() { [ -t 0 ] && read -r -p "${D}Press Enter...${RST}" _ || true; }
ask() { # prompt -> REPLY
  read -r -p "  $1 " REPLY || exit 0
}
menu() {
  [ "$JSON" = 1 ] && usage_err "menu is interactive; it can't be combined with --json"
  while true; do
    clear 2>/dev/null || true
    local b s
    b=$(branch)
    printf '\n%s\n' "${B}${C} shipgo ${VERSION}${RST}  ${D}[$b]${RST}"
    hr
    cat <<'EOF'
  DAILY                      SAFETY / RECOVERY
   1) Status                  20) Scan for secrets
   2) Start branch            21) Undo last commit
   3) Smart commit            22) Recover (reflog)
   4) Push                    23) Backups
   5) Sync                    24) Doctor
   6) Pull --rebase
   7) Pull request          RELEASE
   8) Draft PR                25) Next version
                              26) Changelog
  ADVANCED                    27) Release (auto)
  10) First push (-u)         28) Tag
  11) All branches            29) List tags
  12) Tags                    30) Delete tag
  13) Force push
  14) Dry-run push          INFO
  15) Delete remote branch    31) Log
  16) Push remote/branch      32) Branches
  17) Amend                   33) Open in browser
  18) Cleanup merged          34) Whoami
  19) WIP commit              35) GitLab MR
   0) Exit
EOF
    read -r -p "  Choose> " s || exit 0
    case "$s" in
      0 | q | Q | exit) exit 0 ;;
      1) cmd_status ;; 2)
        ask "Branch name:"
        cmd_start "$REPLY"
        ;;
      3) cmd_commit ;; 4) cmd_push ;; 5) cmd_sync ;; 6) cmd_pull ;;
      7) cmd_pr ;; 8) cmd_draft_pr ;; 10) cmd_up ;; 11) cmd_all ;; 12) cmd_tags ;;
      13) cmd_force ;; 14) cmd_dry ;; 15) cmd_del ;; 16) cmd_remote ;;
      17) cmd_amend ;; 18) cmd_cleanup ;; 19) cmd_wip ;;
      20) cmd_scan ;; 21) cmd_undo ;; 22)
        ask "Entry number (blank to list):"
        cmd_recover "$REPLY"
        ;;
      23) cmd_backups ;; 24) cmd_doctor ;; 25) cmd_next_version ;; 26) cmd_changelog ;;
      27) cmd_release auto ;; 28)
        ask "Tag name:"
        cmd_tag "$REPLY"
        ;;
      29) cmd_tag_list ;; 30)
        ask "Tag to delete:"
        cmd_tag_del "$REPLY"
        ;;
      31) cmd_log ;; 32) cmd_branches ;; 33) cmd_open ;; 34) cmd_whoami ;; 35) cmd_mr ;;
      *) warn "Invalid." ;;
    esac
    pause
  done
}

# ------------------------------------------------------------------ upgrade ---
fetch_url() {
  if command -v curl >/dev/null 2>&1; then curl -fsSL "$1" -o "$2"; elif command -v wget >/dev/null 2>&1; then wget -qO "$2" "$1"; else return 1; fi
}
ver_num() {
  local v="${1#v}" M m p
  v="${v%%-*}"
  IFS=. read -r M m p <<<"$v"
  echo $((${M:-0} * 1000000 + ${m:-0} * 1000 + ${p:-0}))
}
cmd_upgrade() {
  local check=0 force=0 base tmp latest newer=false
  while [ $# -gt 0 ]; do
    case "$1" in --check) check=1 ;; --force) force=1 ;; *) usage_err "Usage: shipgo upgrade [--check] [--force]" ;; esac
    shift
  done
  base="${SHIPGO_BASE_URL:-https://raw.githubusercontent.com/reyanshraw/shipgo/main}"
  tmp=$(mktemp)
  fetch_url "$base/shipgo.sh" "$tmp" || {
    rm -f "$tmp"
    die "Could not download the latest shipgo (offline?). Source: $base"
  }
  latest=$(sed -n 's/^VERSION="\(.*\)"/\1/p' "$tmp" | head -1)
  [ -n "$latest" ] || {
    rm -f "$tmp"
    die "Downloaded file does not look like shipgo."
  }
  [ "$(ver_num "$latest")" -gt "$(ver_num "$VERSION")" ] && newer=true
  if [ "$check" = 1 ] || { [ "$newer" = false ] && [ "$force" = 0 ]; }; then
    rm -f "$tmp"
    if [ "$newer" = true ]; then info "Update available: $VERSION -> $latest (run: shipgo upgrade)"; else ok "Up to date ($VERSION)."; fi
    result ok true action upgrade current "$VERSION" latest "$latest" update_available "$newer"
    return 0
  fi
  bash -n "$tmp" || {
    rm -f "$tmp"
    die "Downloaded script failed a syntax check; not installing."
  }
  [ -w "$SELF" ] || {
    rm -f "$tmp"
    die "Cannot write $SELF. Try: sudo shipgo upgrade"
  }
  confirm "Upgrade $VERSION -> $latest?" || {
    rm -f "$tmp"
    aborted
    return 4
  }
  run cp "$SELF" "$SELF.bak"
  run install -m 0755 "$tmp" "$SELF" || die "install failed (previous version kept at $SELF.bak)"
  rm -f "$tmp"
  ok "Upgraded to $latest (previous saved as $SELF.bak)."
  result ok true action upgrade current "$VERSION" latest "$latest" update_available false
}

# -------------------------------------------------------------- stale branches
cmd_stale() {
  need_repo
  local days=30 del=0 base="$DEFAULT_BASE" cur now name ts track age merged gone n=0 items="" first=1 flag victims=()
  while [ $# -gt 0 ]; do
    case "$1" in
      --days)
        [ $# -ge 2 ] || usage_err "--days needs a number"
        days="$2"
        shift
        ;;
      --delete) del=1 ;;
      --base)
        [ $# -ge 2 ] || usage_err "--base needs a branch"
        base="$2"
        shift
        ;;
      *) usage_err "Usage: shipgo stale [--days N] [--base B] [--delete]" ;;
    esac
    shift
  done
  [[ $days =~ ^[0-9]+$ ]] || usage_err "--days must be a number"
  git show-ref --verify --quiet "refs/heads/$base" || base="master"
  git show-ref --verify --quiet "refs/heads/$base" || die "Base branch not found."
  cur=$(branch)
  now=$(date +%s)
  [ "$JSON" = 1 ] || title "Branches idle for $days+ days or already merged into $base"
  while IFS='|' read -r name ts track; do
    [ -z "$name" ] && continue
    [ "$name" = "$cur" ] || [ "$name" = "$base" ] && continue
    is_protected "$name" && continue
    age=$(((now - ts) / 86400))
    merged=false
    git merge-base --is-ancestor "$name" "$base" 2>/dev/null && merged=true
    gone=false
    [[ $track == *gone* ]] && gone=true
    if [ "$merged" = true ] || [ "$age" -ge "$days" ] || [ "$gone" = true ]; then
      n=$((n + 1))
      flag=""
      [ "$merged" = true ] && flag="merged "
      [ "$gone" = true ] && flag="${flag}upstream-gone"
      [ "$JSON" = 1 ] || printf '  %-34s %4sd  %s\n' "$name" "$age" "${flag:-idle}"
      [ "$first" = 1 ] || items+=","
      first=0
      items+="{\"name\":$(jstr "$name"),\"age_days\":$age,\"merged\":$merged,\"upstream_gone\":$gone}"
      [ "$merged" = true ] && victims+=("$name")
    fi
  done < <(git for-each-ref --format='%(refname:short)|%(committerdate:unix)|%(upstream:track)' refs/heads)
  if [ "$del" = 1 ] && [ "${#victims[@]}" -gt 0 ]; then
    confirm "Delete ${#victims[@]} merged branch(es) (safe: git branch -d)?" || {
      aborted
      return 4
    }
    for name in "${victims[@]}"; do run git branch -d "$name"; done
  fi
  [ "$JSON" = 1 ] && printf '{"ok":true,"action":"stale","count":%s,"branches":[%s]}\n' "$n" "$items"
  [ "$JSON" = 1 ] || { [ "$n" -eq 0 ] && ok "No stale branches."; }
  [ "$JSON" = 1 ] || { [ "$n" -gt 0 ] && [ "$del" = 0 ] && info "Delete the merged ones safely: shipgo stale --delete"; }
  return 0
}

# ------------------------------------------------- PR checklist & merge (gh) --
pr_load() { # sets PR_* globals
  command -v gh >/dev/null 2>&1 || die "gh (GitHub CLI) is required for checks/merge."
  local line
  line=$(gh pr view --json number,title,url,isDraft,mergeable,reviewDecision,statusCheckRollup --jq '[.number,.title,.url,.isDraft,.mergeable,(.reviewDecision//"NONE"),([.statusCheckRollup[]?|select((.conclusion//.state//"")|test("FAILURE|ERROR|TIMED_OUT|CANCELLED|ACTION_REQUIRED"))]|length),([.statusCheckRollup[]?|select((.status//"COMPLETED")!="COMPLETED" or (.state//"")=="PENDING")]|length),([.statusCheckRollup[]?]|length)]|@tsv' 2>/dev/null) || die "No pull request found for this branch. Create one with: shipgo pr"
  IFS=$'\t' read -r PR_N PR_T PR_URL PR_DRAFT PR_MERGE PR_REVIEW PR_FAIL PR_PEND PR_TOTAL <<<"$line"
  PR_READY=true
  PR_PROBLEMS=""
  [ "$PR_DRAFT" = true ] && PR_READY=false && PR_PROBLEMS+="draft;"
  [ "$PR_MERGE" = CONFLICTING ] && PR_READY=false && PR_PROBLEMS+="conflicts;"
  [ "$PR_REVIEW" = CHANGES_REQUESTED ] && PR_READY=false && PR_PROBLEMS+="changes-requested;"
  [ "$PR_REVIEW" = REVIEW_REQUIRED ] && PR_READY=false && PR_PROBLEMS+="review-required;"
  [ "${PR_FAIL:-0}" -gt 0 ] && PR_READY=false && PR_PROBLEMS+="failing-checks;"
  [ "${PR_PEND:-0}" -gt 0 ] && PR_READY=false && PR_PROBLEMS+="pending-checks;"
  return 0
}
cmd_checks() {
  need_repo
  pr_load
  local m
  if [ "$JSON" = 1 ]; then
    jobj ok true action checks number "$PR_N" url "$PR_URL" ready "$PR_READY" problems "$PR_PROBLEMS" review "$PR_REVIEW" mergeable "$PR_MERGE"
  else
    title "PR #$PR_N  $PR_T"
    m="[OK]"
    [ "$PR_DRAFT" = true ] && m="[X] "
    printf '  %s Ready for review (not a draft)\n' "$m"
    m="[OK]"
    [ "$PR_MERGE" = CONFLICTING ] && m="[X] "
    printf '  %s No merge conflicts (%s)\n' "$m" "$PR_MERGE"
    m="[OK]"
    { [ "$PR_FAIL" -gt 0 ] && m="[X] "; } || { [ "$PR_PEND" -gt 0 ] && m="[..]"; }
    printf '  %s CI: %s failing, %s pending, %s total\n' "$m" "$PR_FAIL" "$PR_PEND" "$PR_TOTAL"
    m="[OK]"
    case "$PR_REVIEW" in CHANGES_REQUESTED | REVIEW_REQUIRED) m="[X] " ;; esac
    printf '  %s Review: %s\n' "$m" "$PR_REVIEW"
    hr
    if [ "$PR_READY" = true ]; then ok "Ready to merge: shipgo merge"; else warn "Not ready: ${PR_PROBLEMS%;}"; fi
    echo "  $PR_URL"
  fi
  [ "$PR_READY" = true ]
}
cmd_merge() {
  need_repo
  local method="$MERGE_METHOD" del="" force=0
  while [ $# -gt 0 ]; do
    case "$1" in
      --squash) method=squash ;;
      --merge) method=merge ;;
      --rebase) method=rebase ;;
      --delete-branch) del="--delete-branch" ;;
      --force-checks) force=1 ;;
      *) usage_err "Usage: shipgo merge [--squash|--merge|--rebase] [--delete-branch] [--force-checks]" ;;
    esac
    shift
  done
  pr_load
  if [ "$PR_READY" != true ]; then
    case "$PR_PROBLEMS" in *conflicts* | *draft*) blocked "PR #$PR_N can't be merged: ${PR_PROBLEMS%;}" ;; esac
    if [ "$force" = 0 ]; then blocked "PR #$PR_N is not ready: ${PR_PROBLEMS%;}. Check with: shipgo checks (override: --force-checks)"; fi
    warn "Merging despite: ${PR_PROBLEMS%;}"
  fi
  confirm "Merge PR #$PR_N ($method)?" || {
    aborted
    return 4
  }
  run gh pr merge "--$method" ${del:+"$del"} || die "merge failed"
  ok "Merged PR #$PR_N."
  result ok true action merge number "$PR_N" method "$method"
}

# ------------------------------------------------------------ conflict helper
git_state() {
  local g
  g=$(git rev-parse --git-dir)
  if [ -d "$g/rebase-merge" ] || [ -d "$g/rebase-apply" ]; then echo rebase; elif [ -f "$g/MERGE_HEAD" ]; then echo merge; elif [ -f "$g/CHERRY_PICK_HEAD" ]; then echo cherry-pick; else echo none; fi
}
cmd_conflicts() {
  need_repo
  local st act="${1:-}" f files n items="" first=1
  st=$(git_state)
  files=$(git diff --name-only --diff-filter=U)
  case "$act" in
    --abort)
      [ "$st" = none ] && die "Nothing in progress."
      case "$st" in rebase) run git rebase --abort ;; merge) run git merge --abort ;; cherry-pick) run git cherry-pick --abort ;; esac
      ok "Aborted the $st. You are back where you started."
      result ok true action conflicts mode abort
      return 0
      ;;
    --ours | --theirs)
      f="${2:-}"
      [ -n "$f" ] || usage_err "Usage: shipgo conflicts $act <file>"
      [ "$st" = none ] && die "No rebase/merge in progress."
      run git checkout "$act" -- "$f" && run git add -- "$f" || die "could not resolve $f"
      ok "Resolved $f with $act."
      [ "$st" = rebase ] && info "During a rebase, --ours = the branch you rebase ONTO, --theirs = YOUR commit."
      return 0
      ;;
    --continue)
      [ "$st" = none ] && die "Nothing in progress."
      for f in $files; do
        if grep -q '^<<<<<<< \|^>>>>>>> ' "$f" 2>/dev/null; then die "$f still contains conflict markers (<<<<<<<). Edit it, then retry."; fi
        run git add -- "$f"
      done
      case "$st" in
        rebase) GIT_EDITOR=true run git rebase --continue || {
          warn "More conflicts (or an empty commit). Run: shipgo conflicts"
          return 1
        } ;;
        merge) GIT_EDITOR=true run git commit --no-edit || die "commit failed" ;;
        cherry-pick) GIT_EDITOR=true run git cherry-pick --continue || return 1 ;;
      esac
      ok "Continued."
      result ok true action conflicts mode continue
      return 0
      ;;
    "") ;;
    *) usage_err "Usage: shipgo conflicts [--continue|--abort|--ours <f>|--theirs <f>]" ;;
  esac
  if [ "$st" = none ]; then
    ok "No rebase, merge or cherry-pick in progress."
    result ok true action conflicts state none files 0
    return 0
  fi
  if [ "$JSON" = 1 ]; then
    for f in $files; do
      [ "$first" = 1 ] || items+=","
      first=0
      items+="$(jstr "$f")"
    done
    printf '{"ok":true,"action":"conflicts","state":"%s","files":[%s]}\n' "$st" "$items"
    return 0
  fi
  title "A $st is in progress"
  if [ -z "$files" ]; then ok "No conflicted files. Continue with: shipgo conflicts --continue"; else
    for f in $files; do
      n=$(grep -c '^<<<<<<< ' "$f" 2>/dev/null || true)
      printf '  [X] %-40s %s conflict block(s)\n' "$f" "${n:-0}"
    done
    hr
    info "1. Open each file, keep the right lines, delete the <<<<<<< ======= >>>>>>> markers"
    info "   or take one whole side:  shipgo conflicts --ours <file> | --theirs <file>"
    info "2. Then:  shipgo conflicts --continue      (or give up: shipgo conflicts --abort)"
  fi
}
cmd_rebase() {
  need_repo
  local base="${1:-$DEFAULT_BASE}" r target b
  b=$(branch)
  r=$(remote_default)
  detached && die "Detached HEAD."
  [ "$(git_state)" != none ] && {
    cmd_conflicts
    return 1
  }
  guard_hard "$b" "rebase"
  run git fetch "$r" "$base" >/dev/null 2>&1 || warn "Could not fetch $r/$base; using local state."
  target="$base"
  git rev-parse -q --verify "refs/remotes/$r/$base" >/dev/null 2>&1 && target="$r/$base"
  backup
  info "Rebasing $b onto $target"
  if ! run git rebase --autostash "$target"; then
    warn "Rebase stopped on conflicts."
    cmd_conflicts
    return 1
  fi
  ok "Rebased $b onto $target."
  result ok true action rebase branch "$b" onto "$target"
}

# -------------------------------------------------- identity & commit signing -
identity_problems() { # prints one problem per line
  local n e pat okmail=0
  n=$(git config user.name 2>/dev/null || true)
  e=$(git config user.email 2>/dev/null || true)
  [ -n "$n" ] || echo "user.name is not set (git config --global user.name \"Your Name\")"
  [ -n "$e" ] || echo "user.email is not set (git config --global user.email you@example.com)"
  if [ -n "$e" ] && [ -n "$ALLOWED_EMAILS" ]; then
    set -f
    for pat in $ALLOWED_EMAILS; do case "$e" in $pat) okmail=1 ;; esac; done
    set +f
    [ "$okmail" = 1 ] || echo "email '$e' is not allowed here (ALLOWED_EMAILS: $ALLOWED_EMAILS)"
  fi
  if [ "$REQUIRE_SIGNING" = true ]; then
    [ "$(git config --bool commit.gpgsign 2>/dev/null)" = true ] || echo "commit signing is required but commit.gpgsign is off (shipgo identity sign ssh)"
  fi
}
identity_guard() {
  local p
  p=$(identity_problems)
  [ -z "$p" ] && return 0
  err "Identity check failed:"
  printf '%s\n' "$p" | while IFS= read -r l; do err "  $l"; done
  [ "$JSON" = 1 ] && jobj ok false error identity code 3
  exit 3
}
cmd_identity() {
  need_repo
  local act="${1:-status}" p key fmt sig
  case "$act" in
    status | check)
      p=$(identity_problems)
      sig=$(git log -1 --format=%G? 2>/dev/null || echo N)
      if [ "$JSON" = 1 ]; then
        jobj ok "$([ -z "$p" ] && echo true || echo false)" action identity name "$(git config user.name || true)" email "$(git config user.email || true)" signing "$(git config --bool commit.gpgsign || echo false)" last_commit_signature "$sig" problems "$(printf '%s' "$p" | tr '\n' ';')"
      else
        title Identity
        printf '  %-12s %s\n' name "$(git config user.name || echo NOT SET)"
        printf '  %-12s %s\n' email "$(git config user.email || echo NOT SET)"
        printf '  %-12s %s\n' "sign commits" "$(git config --bool commit.gpgsign || echo false)  (format: $(git config gpg.format || echo openpgp))"
        printf '  %-12s %s\n' "last commit" "signature status $sig  (G=good N=unsigned)"
        if [ -n "$p" ]; then
          hr
          printf '%s\n' "$p" | while IFS= read -r l; do err "$l"; done
        else ok "Identity looks good."; fi
      fi
      [ -z "$p" ] || return 3
      ;;
    sign)
      fmt="${2:-ssh}"
      case "$fmt" in
        ssh)
          key="${3:-$HOME/.ssh/id_ed25519.pub}"
          [ -f "$key" ] || die "Public key not found: $key (create one: ssh-keygen -t ed25519)"
          confirm "Sign all commits and tags with SSH key $key (global git config)?" || {
            aborted
            return 4
          }
          run git config --global gpg.format ssh
          run git config --global user.signingkey "$key"
          run git config --global commit.gpgsign true
          run git config --global tag.gpgsign true
          ok "Signing enabled with $key. Add it on GitHub as a *signing* key."
          ;;
        gpg)
          key="${3:-}"
          [ -n "$key" ] || usage_err "Usage: shipgo identity sign gpg <KEYID>"
          confirm "Sign all commits and tags with GPG key $key?" || {
            aborted
            return 4
          }
          run git config --global user.signingkey "$key"
          run git config --global commit.gpgsign true
          run git config --global tag.gpgsign true
          ok "Signing enabled with $key."
          ;;
        *) usage_err "Usage: shipgo identity sign [ssh|gpg] [key]" ;;
      esac
      result ok true action identity mode sign
      ;;
    *) usage_err "Usage: shipgo identity [status|sign ssh|sign gpg KEYID]" ;;
  esac
}

# ------------------------------------------------------- daily: lint, standup -
cmd_lint_commits() {
  need_repo
  local range="${1:-}" r h s bad=0 total=0
  r=$(remote_default)
  if [ -z "$range" ]; then
    if git rev-parse -q --verify "refs/remotes/$r/$DEFAULT_BASE" >/dev/null 2>&1; then range="$r/$DEFAULT_BASE..HEAD"; else range="HEAD"; fi
  fi
  while IFS=$'\t' read -r h s; do
    [ -z "$h" ] && continue
    case "$s" in Merge* | Revert* | fixup!* | squash!*) continue ;; esac
    total=$((total + 1))
    if ! [[ $s =~ $CC_RE ]]; then
      bad=$((bad + 1))
      err "  $h  $s"
    fi
  done < <(git log --no-merges --format='%h%x09%s' "$range" 2>/dev/null)
  result ok "$([ "$bad" -eq 0 ] && echo true || echo false)" action lint_commits count "$total" findings "$bad"
  if [ "$bad" -gt 0 ]; then
    err "$bad of $total commit(s) are not Conventional Commits (type(scope): summary)."
    return 3
  fi
  ok "All $total commit(s) follow Conventional Commits."
}
cmd_standup() {
  need_repo
  local days=1 e out n
  while [ $# -gt 0 ]; do
    case "$1" in --days)
      [ $# -ge 2 ] || usage_err "--days needs a number"
      days="$2"
      shift
      ;;
    *) usage_err "Usage: shipgo standup [--days N]" ;; esac
    shift
  done
  [[ $days =~ ^[0-9]+$ ]] || usage_err "--days must be a number"
  e=$(git config user.email || true)
  out=$(git log --all --no-merges --since="$days days ago" --author="$e" --date=short --format='%ad  %h  %s' 2>/dev/null)
  n=$(printf '%s' "$out" | grep -c . || true)
  if [ "$JSON" = 1 ]; then printf '{"ok":true,"action":"standup","count":%s,"log":%s}\n' "$n" "$(jstr "$out")"; else
    title "What you shipped (last $days day(s))"
    if [ -z "$out" ]; then info "No commits by $e."; else printf '%s\n' "$out"; fi
  fi
}

# -------------------------------------------------------------- manual / help -
cmd_man() {
  local page
  page="$(dirname "$SELF")/man/shipgo.1"
  if man shipgo >/dev/null 2>&1; then
    man shipgo
  elif [ -f "$page" ] && man -l "$page" >/dev/null 2>&1; then man -l "$page"
  else
    usage
    info "Full manual: docs/manual.md (man page: man/shipgo.1)"
  fi
}
help_topic() {
  case "$1" in
    commit | c) cat <<'T'
shipgo commit [-m MSG] [-t TYPE] [-s SCOPE] [-a|-A] [--breaking]
  Makes a Conventional Commit. With no -m it infers type (docs/test/ci/build/feat/fix/chore)
  from your staged files and branch name, a scope from the common top directory, and a
  summary. Interactive: Enter accepts. Non-interactive: needs -m or --yes.
  -a stages tracked changes, -A stages everything. The staged diff is secret-scanned first.
  On a protected branch it offers to create a new branch for the commit (AUTO_BRANCH).
T
      ;;
    push | p) cat <<'T'
shipgo push
  Pushes the current branch, setting the upstream on first push. Refuses when behind
  (run shipgo sync). Scans the commits being published for secrets. Protected branches ask
  for confirmation interactively and are blocked otherwise (use --allow-protected).
T
      ;;
    scan) cat <<'T'
shipgo scan [--all | --push | --range A...B]
  Looks for credential patterns (AWS/GitHub/Slack/Google keys, private keys, key=value
  secrets) and sensitive filenames (.env, id_rsa, *.pem). Prints file:line only.
  Default scans staged changes. Exit 3 when something is found. Skip once: --no-scan.
T
      ;;
    release) cat <<'T'
shipgo release <vX.Y.Z|auto|major|minor|patch> [--draft] [--prerelease] [--notes-file F] [--no-gh]
  Needs a clean tree, in sync with upstream. Builds notes from Conventional Commits since
  the last tag, prepends them to CHANGELOG.md (if it exists), commits, tags, pushes the tag
  and publishes a GitHub release via gh. "auto" picks major/minor/patch from the commits.
T
      ;;
    hooks) cat <<'T'
shipgo hooks install|uninstall|status [--force]
  Installs pre-commit (secret scan + identity), commit-msg (when STRICT_COMMITS=true) and
  pre-push (protected branches + scan) so plain git gets the same protection.
  Override a protected push once: SHIPGO_ALLOW_PROTECTED=1 git push
T
      ;;
    recover | undo | backups | restore) cat <<'T'
Recovery: undo, amend, force, sync and rebase save refs/shipgo/backup/<branch>/<time> first.
  shipgo backups          list backups        shipgo restore N   put backup N on a new branch
  shipgo recover          browse the reflog   shipgo recover N   rescue reflog entry N
  Nothing is overwritten: restores always go to a new branch.
T
      ;;
    stale) cat <<'T'
shipgo stale [--days N] [--base B] [--delete]
  Lists local branches that are merged, idle for N+ days (default 30) or whose upstream is
  gone. --delete removes only merged ones with the safe "git branch -d".
T
      ;;
    checks | merge) cat <<'T'
shipgo checks      PR checklist for the current branch (needs gh): draft, conflicts, CI, review.
shipgo merge [--squash|--merge|--rebase] [--delete-branch] [--force-checks]
  Merges only when the checklist passes (conflicts/drafts can never be forced). Exit 1 from
  checks means "not ready". Default method: MERGE_METHOD (squash).
T
      ;;
    conflicts | rebase) cat <<'T'
shipgo rebase [base]     Rebase onto origin/<base> with a backup and autostash.
shipgo conflicts         Show state and conflicted files with step-by-step guidance.
shipgo conflicts --ours F | --theirs F | --continue | --abort
  In a rebase, --ours is the branch you rebase onto and --theirs is YOUR commit.
T
      ;;
    identity | sign) cat <<'T'
shipgo identity                 Show name, email, signing and the last commit's signature.
shipgo identity sign ssh [key]  Turn on SSH commit+tag signing globally.
Config: REQUIRE_SIGNING=true blocks unsigned commits; ALLOWED_EMAILS="*@corp.com" blocks
commits made with another email (great for work repos). Checked on commit and in the hook.
T
      ;;
    upgrade) cat <<'T'
shipgo upgrade [--check] [--force]
  Downloads the newest shipgo.sh, syntax-checks it, keeps the old one as shipgo.sh.bak.
  --check only reports. If installed by brew/scoop/npm, upgrade with that tool instead.
T
      ;;
    dash) cat <<'T'
shipgo dash   Full-screen dashboard. tab pane | j/k move | enter checkout | p push | s sync
              c commit | f fetch | u undo | r refresh | q quit.  --once prints one frame.
T
      ;;
    config) cat <<'T'
Config lives in ~/.shipgorc (data, never executed) plus an optional repo .shipgo.yml that can
only tighten safety. Keys: DEFAULT_REMOTE DEFAULT_BASE PROTECTED_BRANCHES PROTECT_PUSH
CONFIRM_FORCE SECRET_SCAN AUTO_BRANCH STRICT_COMMITS CHANGELOG_FILE REQUIRE_SIGNING
ALLOWED_EMAILS MERGE_METHOD.   shipgo config KEY VALUE  to set one.
T
      ;;
    json | exit-codes | agents) cat <<'T'
--json prints exactly one JSON object on stdout; human messages go to stderr.
Exit codes: 0 ok, 1 error, 2 usage, 3 blocked by a safety rule, 4 aborted at a prompt.
Unattended: shipgo config PROTECT_PUSH block, then use --yes --json.
T
      ;;
    *) usage_err "No help topic '$1'. Try: commit push scan release hooks recover stale checks conflicts identity upgrade dash config json" ;;
  esac
}

# -------------------------------------------------------------------- hooks ---
cmd_hook() { # internal: invoked by installed git hooks
  local h="${1:-}"
  shift
  [ "$INSIDE" = 1 ] && return 0 # shipgo already ran these checks itself
  need_repo
  QUIET=1
  case "$h" in
    pre-commit)
      identity_guard
      gate_scan --cached
      ;;
    commit-msg)
      [ "$STRICT_COMMITS" = true ] || return 0
      local m
      m=$(head -n1 "${1:-}" 2>/dev/null)
      case "$m" in Merge* | Revert* | fixup!* | squash!*) return 0 ;; esac
      [[ $m =~ $CC_RE ]] || die_c 3 "Commit message must follow Conventional Commits: type(scope): summary"
      ;;
    pre-push)
      local lr ls rr rs b range
      while read -r lr ls rr rs; do
        : "$lr"
        case "$ls" in 0000000*) continue ;; esac
        case "$rr" in
          refs/heads/*)
            b="${rr#refs/heads/}"
            if is_protected "$b" && [ "$PROTECT_PUSH" != allow ] && [ "$ALLOW_PROTECTED" != 1 ]; then
              die_c 3 "'$b' is protected. Use a branch (shipgo start), or override once: SHIPGO_ALLOW_PROTECTED=1 git push"
            fi
            ;;
        esac
        case "$rs" in 0000000*) range=$(push_range "$(remote_default)") ;; *) range="$rs...$ls" ;; esac
        gate_scan "$range"
      done
      ;;
  esac
  return 0
}
cmd_hooks() {
  need_repo
  local act="${1:-status}" force=0 d h f
  [ "${2:-}" = "--force" ] && force=1
  d=$(git rev-parse --git-path hooks)
  mkdir -p "$d"
  for h in pre-commit commit-msg pre-push; do
    f="$d/$h"
    case "$act" in
      install)
        if [ -f "$f" ] && ! grep -q 'shipgo-managed' "$f"; then
          if [ "$force" = 1 ]; then run mv "$f" "$f.pre-shipgo" && info "Saved existing $h as $h.pre-shipgo"; else
            warn "$h already exists (not shipgo's); skipped. Use: shipgo hooks install --force"
            continue
          fi
        fi
        if [ "$DRY" = 1 ]; then info "[dry-run] would write $f"; else
          printf '#!/bin/sh\n# shipgo-managed hook — remove with: shipgo hooks uninstall\nSG=%q\n[ -x "$SG" ] || SG=$(command -v shipgo) || exit 0\nexec "$SG" _hook %s "$@"\n' "$SELF" "$h" >"$f"
          chmod +x "$f"
          ok "Installed $h"
        fi
        ;;
      uninstall)
        if [ -f "$f" ] && grep -q 'shipgo-managed' "$f"; then
          run rm -f "$f"
          ok "Removed $h"
          [ -f "$f.pre-shipgo" ] && run mv "$f.pre-shipgo" "$f" && info "Restored original $h"
        fi
        ;;
      status)
        if [ -f "$f" ] && grep -q 'shipgo-managed' "$f"; then echo "  $h: installed"; elif [ -f "$f" ]; then echo "  $h: other hook"; else echo "  $h: none"; fi
        ;;
      *) usage_err "Usage: shipgo hooks [install|uninstall|status] [--force]" ;;
    esac
  done
  result ok true action hooks mode "$act"
}

# --------------------------------------------------------------- dashboard ---
# Full-screen TUI: Status | Branches | Log.  Keys are shown in the footer.
dash_box() { # title row col width height active  (plain text lines on stdin; sel = highlighted index or -1)
  local t="$1" r="$2" c="$3" w="$4" h="$5" act="$6" sel="${7:--1}" i=0 line col="$D" inner=$(($4 - 2))
  [ "$act" = 1 ] && col="$C"
  printf '\033[%d;%dH%s┌─ %s%s%s%s' "$r" "$c" "$col" "$B" "$t" "$RST" "$col"
  printf ' %s┐%s' "$(printf '%*s' $((w - 5 - ${#t})) '' | tr ' ' '─')" "$RST"
  while [ $i -lt $((h - 2)) ]; do
    IFS= read -r line || line=""
    printf '\033[%d;%dH%s│%s' $((r + 1 + i)) "$c" "$col" "$RST"
    if [ "$i" = "$sel" ]; then printf '\033[7m%-*.*s\033[0m' "$inner" "$inner" "$line"; else printf '%-*.*s' "$inner" "$inner" "$line"; fi
    printf '%s│%s' "$col" "$RST"
    i=$((i + 1))
  done
  printf '\033[%d;%dH%s└%s┘%s' $((r + h - 1)) "$c" "$col" "$(printf '%*s' $((w - 2)) '' | tr ' ' '─')" "$RST"
}
dash_frame() { # pane selB selL msg
  local pane="$1" sb="$2" sl="$3" msg="$4" R_="${LINES:-$(tput lines 2>/dev/null || echo 28)}" C_="${COLUMNS:-$(tput cols 2>/dev/null || echo 100)}"
  local lw=$((C_ * 2 / 5)) b u a bh pr=""
  [ "$lw" -lt 36 ] && lw=36
  local rw=$((C_ - lw)) sh=11 bh_=$((R_ - 2 - 11))
  b=$(branch)
  u=$(upstream)
  a=$(ahead)
  bh=$(behind)
  is_protected "$b" && pr=" (protected)"
  printf '\033[H\033[2J\033[1;1H%s shipgo %s %s  %s%s%s' "${B}${C}" "$VERSION" "${RST}" "$b" "$pr" "${D}  ${u:-no upstream}${RST}"
  {
    echo "branch    $b$pr"
    echo "upstream  ${u:-none}"
    echo "ahead     $a    behind  $bh"
    echo "staged    $(git diff --cached --name-only | cnt)    unstaged $(git diff --name-only | cnt)"
    echo "untracked $(git ls-files --others --exclude-standard | cnt)"
    echo "last tag  $(last_tag)"
    git status -s | head -4
  } | dash_box "Status" 2 1 "$lw" "$sh" 0
  git branch --format='%(HEAD) %(refname:short) %(upstream:track)' | dash_box "Branches" $((2 + sh)) 1 "$lw" "$bh_" "$([ "$pane" = 1 ] && echo 1 || echo 0)" "$([ "$pane" = 1 ] && echo "$sb" || echo -1)"
  git log --oneline --decorate --color=never -n 300 2>/dev/null | dash_box "Log" 2 $((lw + 1)) "$rw" $((R_ - 2)) "$([ "$pane" = 2 ] && echo 1 || echo 0)" "$([ "$pane" = 2 ] && echo "$sl" || echo -1)"
  printf '\033[%d;1H%s%s%s' "$R_" "${D}" "tab pane · j/k move · enter checkout · p push · s sync · c commit · f fetch · u undo · r refresh · q quit  ${RST}${Y}${msg}" "${RST}"
}
cmd_dash() {
  need_repo
  if [ "${1:-}" = "--once" ]; then
    dash_frame 1 0 0 ""
    echo
    return 0
  fi
  { [ -t 0 ] && [ -t 1 ]; } || die "dash needs an interactive terminal (try: shipgo dash --once)"
  local pane=1 sb=0 sl=0 k k2 msg="" nb nl
  tput smcup 2>/dev/null
  tput civis 2>/dev/null
  trap 'tput cnorm 2>/dev/null; tput rmcup 2>/dev/null' EXIT
  while true; do
    nb=$(git branch | cnt)
    nl=$(git log --oneline -n 300 2>/dev/null | cnt)
    dash_frame "$pane" "$sb" "$sl" "$msg"
    msg=""
    IFS= read -rsn1 k || break
    if [ "$k" = $'\033' ]; then
      read -rsn2 -t 1 k2 || true
      case "$k2" in '[A') k=k ;; '[B') k=j ;; esac
    fi
    case "$k" in
      q | Q) break ;;
      $'\t') pane=$((3 - pane)) ;;
      j) if [ "$pane" = 1 ]; then [ $sb -lt $((nb - 1)) ] && sb=$((sb + 1)); else [ $sl -lt $((nl - 1)) ] && sl=$((sl + 1)); fi ;;
      k) if [ "$pane" = 1 ]; then [ $sb -gt 0 ] && sb=$((sb - 1)); else [ $sl -gt 0 ] && sl=$((sl - 1)); fi ;;
      '') # Enter
        if [ "$pane" = 1 ]; then
          local target
          target=$(git branch --format='%(refname:short)' | sed -n "$((sb + 1))p")
          if git checkout "$target" >/dev/null 2>&1; then msg="Switched to $target"; else msg="Checkout failed (uncommitted changes?)"; fi
        fi
        ;;
      r) msg="Refreshed" ;;
      p | s | c | f | u)
        tput rmcup 2>/dev/null
        tput cnorm 2>/dev/null
        case "$k" in p) cmd_push ;; s) cmd_sync ;; c) cmd_commit ;; f) cmd_fetch ;; u) cmd_undo ;; esac
        pause
        tput smcup 2>/dev/null
        tput civis 2>/dev/null
        ;;
    esac
  done
}

usage() {
  cat <<EOF
${B}shipgo ${VERSION}${RST} — safe, scriptable Git workflow tool

${B}USAGE${RST}  shipgo [global options] <command> [args]

${B}DAILY${RST}
  dash|ui               Full-screen dashboard (status, branches, log)
  status|st             Branch, upstream, ahead/behind, dirty counts
  start <name> [type]   New branch (feat/fix/...) from ${DEFAULT_BASE}
  commit|c [opts]       Smart Conventional Commit (-m -t -s -a -A --breaking)
  push|p                Push current branch (secret-scanned)
  sync                  fetch + pull --rebase + push
  pr|draft-pr [title]   GitHub PR / draft PR      mr [title]  GitLab MR

${B}PULL REQUESTS & BRANCH HYGIENE${RST}
  checks                PR checklist: draft, conflicts, CI, review (gh)
  merge [--squash|--rebase|--merge]   Merge only when the checklist passes
  rebase [base]         Rebase onto origin/base with backup + autostash
  conflicts [--continue|--abort|--ours F|--theirs F]   Guided conflict help
  stale [--days N] [--delete]   Merged / idle / upstream-gone branches
  lint-commits [range]  Check Conventional Commits  ·  standup [--days N]  What you shipped

${B}IDENTITY & UPDATES${RST}
  identity [sign ssh]   Name/email/signing check (REQUIRE_SIGNING, ALLOWED_EMAILS)
  upgrade [--check]     Self-update       help <topic>  Detailed help      man  Manual page

${B}SAFETY & RECOVERY${RST}
  hooks install|uninstall|status   Git hooks: secret scan, protected pushes, commit format
  scan [--all|--push]   Look for secrets in staged / working / outgoing changes
  undo                  Soft-undo last commit (with backup)
  recover [n]           List reflog / rescue entry n into a new branch
  backups               List automatic backups     restore <n>  Rescue one
  force|f               --force-with-lease (never on protected branches)
  amend [-m msg]        Amend (+ safe force push if already pushed)

${B}RELEASES${RST}
  next-version          Suggest next semver from commit history
  changelog [from] [to] Markdown changelog from Conventional Commits
  release <v|auto|major|minor|patch> [--draft] [--prerelease] [--notes-file F] [--no-gh]
  (release also updates CHANGELOG.md when it exists; --no-changelog to skip)
  tag <n> [m]   tag-list   tag-del <n>

${B}OTHER${RST}
  up|first  all  tags  dry  del [branch]  remote [r] [src] [dst]
  pull  fetch [remote]  prune  cleanup [base] [--gone]  wip  stash  stash-pop
  info  log [n]  branches  ahead  behind  whoami  doctor  ping  open  compare [base]
  config [key] [value]  init-config  init [dir]  clone <url> [dir]  menu  help  version

${B}GLOBAL OPTIONS${RST}
  --json              Machine-readable output on stdout (messages go to stderr)
  -n, --dry-run       Print every mutating git command instead of running it
  -y, --yes           Answer yes to confirmations (SHIPGO_YES=1)
  --no-scan           Skip the secret scan once
  --allow-protected   Allow an action on a protected branch (needs intent)
  -q, --quiet         Fewer messages        --no-color

${B}EXIT CODES${RST}  0 ok · 1 error · 2 usage · 3 blocked by safety rule · 4 aborted
EOF
}

main() {
  local rest=() a seen_cmd=0
  for a in "$@"; do
    if [ "$seen_cmd" = 0 ]; then
      case "$a" in
        -n | --dry-run)
          DRY=1
          continue
          ;;
        -y | --yes)
          YES=1
          continue
          ;;
        -q | --quiet)
          QUIET=1
          continue
          ;;
      esac
    fi
    case "$a" in
      --json)
        JSON=1
        continue
        ;;
      --dry-run)
        DRY=1
        continue
        ;;
      --yes)
        YES=1
        continue
        ;;
      --quiet)
        QUIET=1
        continue
        ;;
      --no-scan)
        NO_SCAN=1
        continue
        ;;
      --allow-protected)
        ALLOW_PROTECTED=1
        continue
        ;;
      --no-color)
        NO_COLOR=1
        continue
        ;;
    esac
    case "$a" in -*) ;; *) seen_cmd=1 ;; esac
    rest+=("$a")
  done
  set -- ${rest[@]+"${rest[@]}"}
  setup_colors
  load_config
  load_repo_config
  export SHIPGO_INSIDE=1

  local c="${1:-}"
  [ -n "$c" ] && shift
  case "$c" in
    "" | menu | -i | --interactive)
      need_repo
      menu
      ;;
    help | -h | --help) if [ -n "${1:-}" ]; then help_topic "$1"; else usage; fi ;;
    man) cmd_man ;;
    upgrade | update | self-update) cmd_upgrade "$@" ;;
    stale) cmd_stale "$@" ;;
    checks) cmd_checks ;;
    merge) cmd_merge "$@" ;;
    conflicts) cmd_conflicts "$@" ;;
    rebase) cmd_rebase "$@" ;;
    identity | id) cmd_identity "$@" ;;
    lint-commits) cmd_lint_commits "$@" ;;
    standup) cmd_standup "$@" ;;
    version | -v | --version) if [ "$JSON" = 1 ]; then jobj ok true version "$VERSION"; else echo "shipgo $VERSION"; fi ;;
    status | st) cmd_status ;;
    push | p) cmd_push ;;
    up | first) cmd_up "$@" ;;
    all) cmd_all "$@" ;;
    tags) cmd_tags "$@" ;;
    force | f) cmd_force ;;
    dry | dry-run) cmd_dry "$@" ;;
    del | delete | rm) cmd_del "$@" ;;
    remote | to) cmd_remote "$@" ;;
    undo) cmd_undo ;;
    recover) cmd_recover "$@" ;;
    backups) cmd_backups ;;
    restore) cmd_restore "$@" ;;
    dash | ui | tui) cmd_dash "$@" ;;
    hooks) cmd_hooks "$@" ;;
    _hook) cmd_hook "$@" ;;
    sync) cmd_sync ;;
    pull) cmd_pull ;;
    fetch) cmd_fetch "$@" ;;
    prune) cmd_prune ;;
    amend) cmd_amend "$@" ;;
    cleanup) cmd_cleanup "$@" ;;
    commit | c) cmd_commit "$@" ;;
    start | branch) cmd_start "$@" ;;
    scan) cmd_scan "$@" ;;
    tag) cmd_tag "$@" ;;
    tag-list) cmd_tag_list ;;
    tag-del | tag-delete) cmd_tag_del "$@" ;;
    changelog) cmd_changelog "$@" ;;
    next-version) cmd_next_version ;;
    release) cmd_release "$@" ;;
    pr) cmd_pr "$@" ;;
    draft-pr) cmd_draft_pr "$@" ;;
    mr) cmd_mr "$@" ;;
    info) cmd_info ;;
    log) cmd_log "$@" ;;
    branches) cmd_branches ;;
    ahead) cmd_ahead ;;
    behind) cmd_behind ;;
    whoami) cmd_whoami ;;
    doctor) cmd_doctor ;;
    ping) cmd_ping ;;
    open) cmd_open ;;
    compare) cmd_compare "$@" ;;
    config) cmd_config "$@" ;;
    init-config) cmd_init_config ;;
    wip) cmd_wip ;;
    stash) cmd_stash ;;
    stash-pop) cmd_stash_pop ;;
    init) cmd_init "$@" ;;
    clone) cmd_clone "$@" ;;
    *) usage_err "Unknown command: $c  (shipgo help)" ;;
  esac
  exit $?
}
main "$@"
