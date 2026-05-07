#!/usr/bin/env bash
#
# Install everything in this repo as global agent skills, plus any extras
# listed in `skills.txt`.
#
# This script is intended to be invoked by ~/.dotfiles/install.sh after the
# repo has been cloned to ~/.dotfiles/skills, but it works standalone too --
# just `cd` into the repo and run `./install.sh`.
#
# 1. Installs every skill in this repo globally with `npx skills add -g`.
#
# 2. If `skills.txt` exists at the repo root, each non-empty, non-comment line
#    is processed. Supported entry types:
#
#    a) A skill from a git repo (installed via `npx skills add -g`):
#
#         owner/repo
#         owner/repo@<sha>
#         https://github.com/owner/repo
#         https://github.com/owner/repo@<sha>
#         git@github.com:owner/repo.git@<sha>
#
#       When a SHA is given, we clone the repo into a local cache, check out
#       the SHA, and install from the local path -- the `npx skills` CLI
#       itself has no native SHA-pinning.
#
#    b) A global npm package (installed via `npm install -g`):
#
#         npm:<package>
#         npm:<package>@<version>
#
#       Optionally followed by ` :: <post-install command>`, which is
#       executed after install (e.g. for tools that need a one-time setup
#       step). The command runs in a normal shell with the user's PATH.
#
#       Example:
#         npm:agent-browser :: agent-browser install
#
#    Lines beginning with `#` are ignored, as are blank lines and inline
#    `#` trailing comments.

set -euo pipefail

REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PINNED_CACHE_DIR="${HOME}/.cache/dotfiles/skills/pinned"

mkdir -p "${PINNED_CACHE_DIR}"

if ! command -v npx >/dev/null 2>&1; then
  echo "[skills] npx is not on PATH -- skipping skills install."
  echo "[skills] Install Node (e.g. via nvm) and re-run ${REPO_DIR}/install.sh."
  exit 0
fi

# --- 1. Install every skill in this repo --------------------------------------

# `--skill '*'` tells the skills CLI to grab every SKILL.md it finds. If the
# repo currently has none, the CLI prints a message and exits cleanly, so we
# tolerate a non-zero exit too.
echo "[skills] Installing all skills from $(basename "${REPO_DIR}") globally..."
npx --yes skills add "${REPO_DIR}" -g --skill '*' || {
  echo "[skills] No skills installed from local repo (it may be empty)."
}

# --- 2. Process skills.txt ----------------------------------------------------

SKILLS_TXT="${REPO_DIR}/skills.txt"
if [ ! -f "${SKILLS_TXT}" ]; then
  echo "[skills] No skills.txt found -- done."
  exit 0
fi

echo "[skills] Processing ${SKILLS_TXT}..."

install_skill_entry() {
  local spec="$1"   # e.g. owner/repo or full URL
  local sha="$2"    # may be empty

  local url
  case "${spec}" in
    http*|git@*) url="${spec}" ;;
    */*)         url="https://github.com/${spec}.git" ;;
    *)
      echo "[skills] Skipping malformed entry: ${spec}"
      return 0
      ;;
  esac

  if [ -z "${sha}" ]; then
    echo "[skills] Installing ${spec} (latest)..."
    npx --yes skills add "${spec}" -g --skill '*'
    return 0
  fi

  # Pinned: clone-or-fetch into a per-spec cache dir, check out the SHA,
  # and install from the local path.
  local slug
  slug="$(echo "${spec}" | tr '/:@' '___' | tr -cd 'A-Za-z0-9_.-')"
  local dir="${PINNED_CACHE_DIR}/${slug}"

  if [ -d "${dir}/.git" ]; then
    git -C "${dir}" fetch --tags --prune origin
  else
    git clone "${url}" "${dir}"
  fi

  echo "[skills] Pinning ${spec} to ${sha}..."
  git -C "${dir}" checkout --detach "${sha}"

  npx --yes skills add "${dir}" -g --skill '*'
}

install_npm_entry() {
  local pkg="$1"            # e.g. agent-browser or agent-browser@1.2.3
  local post_cmd="$2"       # may be empty

  if ! command -v npm >/dev/null 2>&1; then
    echo "[skills] npm is not on PATH -- cannot install npm:${pkg}; skipping."
    return 0
  fi

  echo "[skills] npm install -g ${pkg}..."
  npm install -g "${pkg}"

  if [ -n "${post_cmd}" ]; then
    echo "[skills] post-install: ${post_cmd}"
    bash -c "${post_cmd}"
  fi
}

# Read line by line, skipping blanks and comments.
while IFS= read -r raw_line || [ -n "${raw_line}" ]; do
  line="${raw_line%%#*}"                        # strip trailing comments
  line="$(echo "${line}" | awk '{$1=$1};1')"    # trim whitespace
  [ -z "${line}" ] && continue

  # Split off an optional ` :: <post-install command>` suffix.
  post_cmd=""
  if [[ "${line}" == *" :: "* ]]; then
    post_cmd="${line#* :: }"
    line="${line%% :: *}"
    post_cmd="$(echo "${post_cmd}" | awk '{$1=$1};1')"
    line="$(echo "${line}" | awk '{$1=$1};1')"
  fi

  case "${line}" in
    npm:*)
      pkg="${line#npm:}"
      install_npm_entry "${pkg}" "${post_cmd}"
      ;;
    *)
      # Skill entry. Split on the LAST `@` for SHA pinning, but keep SSH URLs
      # (git@github.com:...) intact.
      if [[ "${line}" == *"@"* ]] && [[ "${line}" != git@* || "${line}" =~ \.git@ ]]; then
        spec="${line%@*}"
        sha="${line##*@}"
      else
        spec="${line}"
        sha=""
      fi
      install_skill_entry "${spec}" "${sha}"
      if [ -n "${post_cmd}" ]; then
        echo "[skills] (warning) ignoring post-install command on skill entry: ${post_cmd}"
      fi
      ;;
  esac
done < "${SKILLS_TXT}"

echo "[skills] Done."
