#!/usr/bin/env bash
# bash completion for shipgo — source this file or copy to bash-completion.d
_shipgo_complete() {
  local cur="${COMP_WORDS[COMP_CWORD]}" cmds opts
  cmds="push p up first all tags force f dry del rm remote to undo recover backups restore
    sync pull fetch prune amend cleanup commit c start branch scan
    tag tag-list tag-del changelog next-version release
    pr draft-pr mr dash ui hooks upgrade stale checks merge conflicts rebase identity lint-commits standup man status st info log branches ahead behind whoami doctor ping open compare
    config init-config wip stash stash-pop init clone menu help version"
  opts="--json --dry-run --yes --quiet --no-scan --allow-protected --no-color"
  if [[ $cur == -* ]]; then
    # shellcheck disable=SC2207
    COMPREPLY=($(compgen -W "$opts" -- "$cur"))
  else
    # shellcheck disable=SC2207
    COMPREPLY=($(compgen -W "$cmds" -- "$cur"))
  fi
}
complete -F _shipgo_complete shipgo
