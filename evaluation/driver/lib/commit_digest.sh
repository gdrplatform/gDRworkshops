#!/usr/bin/env bash
# Make the digest file that driver/lib/tools.R envinfo uses to verify the package commits of a private R library.
#
#   commit_digest.sh <sources_dir> <COMMITS.txt> > COMMIT_DIGESTS.txt
#
# <sources_dir> holds one git clone per package (<sources_dir>/<package>); COMMITS.txt has one line per package,
# "<package> <branch> <commit>". For every line the script reads the commit from git (not the installed package) and prints
#   <package> <commit> <Version> <md5 of NAMESPACE> <skills digest, or - when the package ships none>
# The skills digest is the md5 of the text of sorted "<relative path> <md5 of the file>" lines of inst/skills. Put the output
# next to COMMITS.txt in the private library: envinfo compares it with the installed DESCRIPTION, NAMESPACE and skills folder.
# Packages for which no clone or no commit is found are listed as comments.
set -uo pipefail
src="${1:?usage: commit_digest.sh <sources_dir> <COMMITS.txt>}"
commits="${2:?usage: commit_digest.sh <sources_dir> <COMMITS.txt>}"
md5() { if command -v md5sum >/dev/null 2>&1; then md5sum | cut -c1-32; else command md5 -q; fi; }
echo "# made by driver/lib/commit_digest.sh from git commits"
while read -r pkg branch commit rest; do
  case "$pkg" in ''|'#'*) continue ;; esac
  repo="$src/$pkg"
  if ! git -C "$repo" cat-file -e "$commit^{commit}" 2>/dev/null; then echo "# $pkg $commit: commit not found in $repo"; continue; fi
  ver="$(git -C "$repo" show "$commit:DESCRIPTION" | sed -n 's/^Version:[[:space:]]*//p' | head -n 1 | tr -d '\r')"
  ns="$(git -C "$repo" show "$commit:NAMESPACE" | md5)"
  sk="-"
  if [ -n "$(git -C "$repo" ls-tree -r --name-only "$commit" inst/skills 2>/dev/null | head -n 1)" ]; then
    sk="$(git -C "$repo" ls-tree -r --name-only "$commit" inst/skills | sed 's|^inst/skills/||' | LC_ALL=C sort | while IFS= read -r f; do
            printf '%s %s\n' "$f" "$(git -C "$repo" show "$commit:inst/skills/$f" | md5)"
          done | md5)"
  fi
  echo "$pkg $commit $ver $ns $sk"
done < "$commits"
