#!/usr/bin/env bash
# End-to-end tests: real git repos in a temp dir, no network.
set -uo pipefail
SHIPGO="${SHIPGO:-$PWD/shipgo.sh}"
PASS=0
FAIL=0
T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT
export HOME="$T/home" GIT_CONFIG_GLOBAL="$T/gitconfig" SHIPGO_CONFIG="$T/shipgorc" NO_COLOR=1
mkdir -p "$HOME"
git config --global user.name "Test"
git config --global user.email "test@example.com"
git config --global init.defaultBranch main
git config --global advice.detachedHead false

sg() { bash "$SHIPGO" "$@"; }
check() { # name expected_code cmd...
  local name="$1" want="$2"
  shift 2
  local out rc
  out=$("$@" 2>&1)
  rc=$?
  if [ "$rc" -eq "$want" ]; then
    PASS=$((PASS + 1))
    echo "  ok   $name"
  else
    FAIL=$((FAIL + 1))
    echo "  FAIL $name (exit $rc, wanted $want)"
    echo "$out" | sed 's/^/       | /'
  fi
  LAST="$out"
}
has() { # name needle
  if printf '%s' "$LAST" | grep -qF -- "$2"; then
    PASS=$((PASS + 1))
    echo "  ok   $1"
  else
    FAIL=$((FAIL + 1))
    echo "  FAIL $1 (missing: $2)"
    echo "$LAST" | sed 's/^/       | /'
  fi
}
hasnt() {
  if printf '%s' "$LAST" | grep -qF -- "$2"; then
    FAIL=$((FAIL + 1))
    echo "  FAIL $1 (unexpected: $2)"
  else
    PASS=$((PASS + 1))
    echo "  ok   $1"
  fi
}

new_repo() {
  rm -rf "$T/remote.git" "$T/work"
  git init -q --bare "$T/remote.git"
  git clone -q "$T/remote.git" "$T/work" 2>/dev/null
  cd "$T/work" || exit 1
  echo hello >README.md
  git add . && git commit -qm "chore: init" && git push -q -u origin main
}

echo "== basics =="
check "version" 0 sg version
has "version text" "shipgo 1.1.0"
check "version json" 0 sg --json version
has "version json body" '"version":"1.1.0"'
check "unknown command exits 2" 2 sg nope
check "help" 0 sg help

new_repo
echo "== status =="
check "status json" 0 sg --json status
has "status branch" '"branch":"main"'
has "status protected" '"protected":true'
has "status ahead is number" '"ahead":0'

echo "== protected branches =="
echo x >>README.md && git commit -qam "docs: tweak"
check "push to main non-interactive blocked" 3 sg push </dev/null
has "message" "protected"
check "--yes alone does not unlock main" 3 sg --yes push </dev/null
check "--allow-protected --yes pushes" 0 sg --allow-protected --yes push </dev/null
check "force on main blocked" 3 sg --yes force </dev/null
has "force message" "protected"
check "amend on main blocked" 3 sg --yes amend </dev/null

echo "== start / smart commit / auto-branch =="
check "start branch" 0 sg start "Add Login Page" feat
has "branch name" "feat/add-login-page"
mkdir -p auth && echo "code" >auth/login.sh && git add auth/login.sh
check "commit suggests feat(auth)" 0 sg --yes commit
has "generated" "feat(auth): add login.sh"
echo "doc" >docs.md && git add docs.md
check "docs-only inferred" 0 sg --yes commit
has "docs type" "docs: add docs.md"
echo "z" >z.txt && git add z.txt
check "bad message warns" 0 sg commit -m "stuff"
has "warning" "Not a Conventional Commit"
echo "y" >y.txt && git add y.txt
check "strict commits blocks" 3 env SHIPGO_CONFIG="$T/strict" bash -c "printf 'STRICT_COMMITS=\"true\"\n' >'$T/strict'; bash '$SHIPGO' commit -m 'stuff'"
git reset -q
check "nothing staged" 1 sg commit -m "feat: x"

echo "== auto-branch when committing on main =="
git checkout -q main
echo "m" >m.txt && git add m.txt
check "commit on main creates branch" 0 sg --yes commit -m "fix(core): patch thing"
has "branch created" "fix/patch-thing"
check "now on new branch" 0 bash -c "git branch --show-current | grep -q 'fix/patch-thing'"
git checkout -q main && git branch -q -D fix/patch-thing

echo "== secret scan =="
git checkout -q feat/add-login-page
printf 'AWS_KEY=%s\n' "AKIA$(printf 'ABCDEFGHIJKLMNOP')" >cfg.txt
git add cfg.txt
check "commit blocked by scan" 3 sg --yes commit -m "feat: add cfg"
has "reports file:line" "cfg.txt:1"
hasnt "never prints the secret" "AKIAABCDEFGH"
check "scan json" 3 sg --json scan
has "scan json findings" '"findings":1'
check "--no-scan overrides" 0 sg --yes --no-scan commit -m "feat: add cfg"
check "push blocked by scan" 3 sg --yes push </dev/null
check "--no-scan push" 0 sg --yes --no-scan push </dev/null
git reset -q --hard HEAD~1 && git push -q -f origin feat/add-login-page 2>/dev/null
echo "secret" >.env && git add -f .env
check ".env filename flagged" 3 sg scan
git reset -q && rm -f .env
echo "KEY=example" >.env.example && git add .env.example
check ".env.example allowed" 0 sg scan
git reset -q && rm -f .env.example

echo "== dry-run =="
echo d >d.txt && git add d.txt && git commit -qm "feat: d"
check "dry-run push does nothing" 0 sg --dry-run push
has "shows command" "[dry-run]"
check "still ahead after dry-run" 0 bash -c "[ \"\$(git rev-list --count @{u}..HEAD)\" = 1 ]"
check "real push" 0 sg --yes push </dev/null

echo "== undo / recover / backups =="
echo u >u.txt && git add u.txt && git commit -qm "feat: u"
check "undo" 0 sg --yes undo
check "undo made a backup" 0 bash -c "git for-each-ref refs/shipgo/backup | grep -q ."
check "backups list" 0 sg backups
has "lists entry" "feat/add-login-page"
check "restore 1" 0 sg restore 1
has "restore branch" "shipgo-restore/"
check "recover lists reflog" 0 sg recover
has "reflog" "commit"
check "recover 1" 0 sg recover 1
has "recover branch" "shipgo-recover/"
git commit -qm "feat: u again"

echo "== fetch with remote arg (was broken) =="
check "fetch origin" 0 sg fetch origin

echo "== amend with force-with-lease =="
git push -q 2>/dev/null
echo more >>u.txt && git add u.txt
check "amend pushed commit" 0 sg --yes amend
has "force pushed" "force-pushed"

echo "== release / changelog =="
git checkout -q main && git merge -q --no-ff feat/add-login-page -m "Merge" 2>/dev/null
git push -q origin main 2>/dev/null
check "next-version suggests minor (feat)" 0 sg next-version
has "first version" "v0.1.0"
check "changelog" 0 sg changelog
has "has features" "### Features"
check "release invalid version" 2 sg release banana
check "release auto (--no-gh)" 0 sg --yes release auto --no-gh
has "tagged" "v0.1.0"
check "tag exists on remote" 0 bash -c "git ls-remote --tags origin | grep -q v0.1.0"
check "release same tag again fails" 1 sg --yes release v0.1.0 --no-gh
echo "page" >p.txt && git add p.txt && git commit -qm "fix: p" && git push -q origin main
check "next is patch after fix" 0 sg next-version
has "patch" "v0.1.1"
echo "bk" >bk.txt && git add bk.txt && git commit -qm "feat!: drop old api" && git push -q origin main
check "breaking => major" 0 sg --json next-version
has "major" '"next":"v1.0.0"'
echo dirty >>README.md
check "release blocked on dirty tree" 3 sg --yes release auto --no-gh
git checkout -q README.md

echo "== web_url fix (ssh remotes) =="
git remote add sshtest git@github.com:owner/repo.git
check "ssh url" 0 bash -c "cd '$T/work' && git config branch.main.remote sshtest && bash '$SHIPGO' --json open"
has "no .git suffix" '"url":"https://github.com/owner/repo"'
git config branch.main.remote origin

echo "== config safety =="
check "config set" 0 sg config DEFAULT_BASE trunk
check "config get" 0 sg config DEFAULT_BASE
has "value" "trunk"
check "config rejects bad key" 2 sg config EVIL x
check "config rejects injection" 2 sg config DEFAULT_REMOTE 'a"; touch /tmp/pwned; "'
check "config file is never executed" 0 bash -c "printf 'DEFAULT_REMOTE=\"x\"\ntouch $T/pwned\n' >'$SHIPGO_CONFIG'; bash '$SHIPGO' version; [ ! -e '$T/pwned' ]"
rm -f "$SHIPGO_CONFIG"

echo "== per-repo .shipgo.yml =="
git checkout -q main
printf 'PROTECTED_BRANCHES: release/*\nSECRET_SCAN: false\nPROTECT_PUSH: allow\nSTRICT_COMMITS: true\n' >.shipgo.yml
check "repo config can't disable scan" 0 sg --json status
has "warns about loosening" "ignored"
git checkout -q -b release/1.x
check "glob protects release/*" 0 bash -c "bash '$SHIPGO' --json status | grep -q '\"protected\":true'"
check "strict commits from repo config" 3 bash -c "echo q >q.txt && git add q.txt && bash '$SHIPGO' commit -m 'nope' --allow-protected"
git reset -q && rm -f q.txt && git checkout -q main && rm -f .shipgo.yml

echo "== hooks =="
git checkout -q -b feat/hooks-test
check "hooks install" 0 sg hooks install
check "hooks status" 0 sg hooks status
has "installed" "pre-commit: installed"
printf 'TOKEN=%s\n' "ghp_$(printf 'a%.0s' $(seq 1 36))" >leak.txt && git add leak.txt
check "plain git commit blocked by hook" 1 git commit -qm "feat: leak"
git reset -q && rm -f leak.txt
git checkout -q main
echo h >h.txt && git add h.txt
check "git commit ok when clean" 0 git commit -qm "chore: h"
check "plain git push to main blocked by hook" 1 git push -q origin main
check "env override allows it" 0 env SHIPGO_ALLOW_PROTECTED=1 git push -q origin main
check "hooks uninstall" 0 sg hooks uninstall
check "hooks gone" 0 bash -c "bash '$SHIPGO' hooks status | grep -q 'pre-push: none'"

echo "== changelog auto-update on release =="
printf '# Changelog\n\n## v0.0.0 - 2020-01-01\n\n- old\n' >CHANGELOG.md && git add CHANGELOG.md && git commit -qm "docs: add changelog" && git push -q origin main
echo n >n.txt && git add n.txt && git commit -qm "feat: shiny" && git push -q origin main
check "release updates CHANGELOG" 0 sg --yes --allow-protected release minor --no-gh
check "new section is first, old one kept" 0 bash -c "[ \"\$(grep -m1 '^## ' CHANGELOG.md | cut -c1-9)\" = '## v0.2.0' ] && grep -q 'shiny' CHANGELOG.md && grep -q -- '- old' CHANGELOG.md"
check "release commit pushed" 0 bash -c "git log -1 --format=%s | grep -q 'chore(release)'"
check "changelog skips release commits" 0 bash -c "! bash '$SHIPGO' changelog v0.1.0 | grep -q 'chore(release)'"

echo "== help topics / manual =="
check "help commit" 0 sg help commit
has "mentions Conventional" "Conventional Commit"
check "help unknown topic" 2 sg help nonsense
check "man page exists" 0 test -f "$(dirname "$SHIPGO")/man/shipgo.1"

echo "== upgrade (offline source) =="
mkdir -p "$T/up" "$T/inst"
sed 's/^VERSION="1.1.0"/VERSION="9.9.9"/' "$SHIPGO" >"$T/up/shipgo.sh"
cp "$SHIPGO" "$T/inst/shipgo"
check "upgrade --check" 0 env SHIPGO_BASE_URL="file://$T/up" bash "$T/inst/shipgo" upgrade --check
has "reports newer" "9.9.9"
check "upgrade --check json" 0 env SHIPGO_BASE_URL="file://$T/up" bash "$T/inst/shipgo" --json upgrade --check
has "json flag" '"update_available":true'
check "upgrade installs" 0 env SHIPGO_BASE_URL="file://$T/up" bash "$T/inst/shipgo" --yes upgrade
check "now new version" 0 bash "$T/inst/shipgo" version
has "9.9.9 installed" "9.9.9"
check "backup kept" 0 test -f "$T/inst/shipgo.bak"
check "already latest" 0 env SHIPGO_BASE_URL="file://$T/up" bash "$T/inst/shipgo" upgrade
has "up to date" "Up to date"
check "offline fails cleanly" 1 env SHIPGO_BASE_URL="file://$T/nope" bash "$T/inst/shipgo" upgrade

echo "== stale branches =="
git checkout -q main
git checkout -q -b old/feature && echo o >o.txt && git add o.txt && GIT_COMMITTER_DATE="2020-01-01T00:00:00" git commit -qm "feat: old" --date="2020-01-01T00:00:00"
git checkout -q main && git merge -q --no-ff old/feature -m "Merge old" && git push -q origin main
git checkout -q -b idle/unmerged && echo i >i.txt && git add i.txt && GIT_COMMITTER_DATE="2020-01-01T00:00:00" git commit -qm "feat: idle" --date="2020-01-01T00:00:00"
git checkout -q main
check "stale lists both" 0 sg stale --days 30
has "merged branch" "old/feature"
has "idle branch" "idle/unmerged"
check "stale json" 0 sg --json stale
has "json merged" '"merged":true'
check "stale --delete" 0 sg --yes stale --delete
check "merged branch gone" 1 git show-ref --verify --quiet refs/heads/old/feature
check "unmerged branch kept" 0 git show-ref --verify --quiet refs/heads/idle/unmerged

echo "== conflict helper =="
printf 'base\n' >c.txt && git add c.txt && git commit -qm "chore: c base" && git push -q origin main
git checkout -q -b conf/x && printf 'mine\n' >c.txt && git commit -qam "feat: mine"
git checkout -q main && printf 'theirs-main\n' >c.txt && git commit -qam "fix: main change" && git push -q origin main
git checkout -q conf/x
check "rebase stops on conflict" 1 sg --yes rebase main
has "lists file" "c.txt"
check "conflicts json" 0 sg --json conflicts
has "state rebase" '"state":"rebase"'
check "continue refuses markers" 1 sg conflicts --continue
has "marker message" "still contains conflict markers"
check "resolve --theirs (my commit)" 0 sg conflicts --theirs c.txt
check "continue" 0 sg conflicts --continue
check "clean again" 0 bash -c "bash '$SHIPGO' conflicts | grep -q 'No rebase'"
check "my change survived" 0 grep -q mine c.txt
git checkout -q main

echo "== identity guard =="
check "identity ok" 0 sg identity
check "identity json" 0 sg --json identity
has "email" '"email":"test@example.com"'
echo id >id.txt && git add id.txt
sg config ALLOWED_EMAILS '*@corp.com' >/dev/null
check "wrong email blocked" 3 sg --yes --allow-protected commit -m "feat: id"
check "identity flags it" 3 sg identity
rm -f "$SHIPGO_CONFIG"
sg config REQUIRE_SIGNING true >/dev/null
check "unsigned blocked" 3 sg --yes --allow-protected commit -m "feat: id"
rm -f "$SHIPGO_CONFIG"
git reset -q && rm -f id.txt

echo "== lint-commits / standup / scan range =="
git checkout -q -b lint/x && echo l >l.txt && git add l.txt && git commit -qm "stuff without type"
check "lint finds bad commit" 3 sg lint-commits
check "lint empty range ok" 0 sg lint-commits HEAD..HEAD
check "standup shows it" 0 sg standup --days 1
has "commit listed" "stuff without type"
check "scan --range clean" 0 sg scan --range "main...HEAD"
git checkout -q main

echo "== checks / merge (fake gh) =="
mkdir -p "$T/bin"
cat >"$T/bin/gh" <<'GH'
#!/bin/sh
case "$*" in
  *"pr view"*) printf '%s\n' "$GH_TSV" ;;
  *"pr merge"*) echo "$*" >>"$GH_LOG" ;;
esac
GH
chmod +x "$T/bin/gh"
ready=$(printf '7\tAdd thing\thttps://x/pull/7\tfalse\tMERGEABLE\tAPPROVED\t0\t0\t3')
failing=$(printf '7\tAdd thing\thttps://x/pull/7\tfalse\tMERGEABLE\tAPPROVED\t1\t0\t3')
conflict=$(printf '7\tAdd thing\thttps://x/pull/7\tfalse\tCONFLICTING\tAPPROVED\t0\t0\t3')
gh_env() { env PATH="$T/bin:$PATH" GH_LOG="$T/gh.log" GH_TSV="$1" bash "$SHIPGO" "${@:2}"; }
check "checks ready" 0 gh_env "$ready" checks
check "checks failing => not ready" 1 gh_env "$failing" checks
check "checks json" 1 gh_env "$failing" --json checks
has "json problems" "failing-checks"
check "merge blocked by failing CI" 3 gh_env "$failing" --yes merge
check "merge can force past CI" 0 gh_env "$failing" --yes merge --force-checks
check "merge never forces conflicts" 3 gh_env "$conflict" --yes merge --force-checks
check "merge ready (rebase)" 0 gh_env "$ready" --yes merge --rebase
check "gh got --rebase" 0 grep -q -- "--rebase" "$T/gh.log"

echo "== dashboard =="
check "dash --once renders panes" 0 env COLUMNS=100 LINES=28 bash "$SHIPGO" dash --once
has "status pane" "Status"
has "branches pane" "Branches"
has "log pane" "Log"
check "dash needs a tty" 1 bash "$SHIPGO" dash </dev/null

echo "== doctor / whoami json =="
check "doctor json" 0 sg --json doctor
has "doctor git" '"git":"git version'
check "tag-list json" 0 sg --json tag-list
has "tags" '"tags":["v0.2.0","v0.1.0"]'

echo
echo "passed: $PASS  failed: $FAIL"
[ "$FAIL" -eq 0 ]
