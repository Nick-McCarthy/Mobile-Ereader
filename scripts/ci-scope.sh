#!/usr/bin/env bash
# Decides how much of CI a pull request needs, from the files it changes. See docs/CI_AND_BUILD.md#what-runs-when.
# Usage: EVENT=<github.event_name> SHARD=<app|reader> scripts/ci-scope.sh >> "$GITHUB_ENV"
#   Prints RUN_BUILD=true or RUN_BUILD=false: whether this shard builds the app and runs its tests.
#   Run on the pull request's merge commit (checked out with fetch-depth: 2), whose first parent is the base.
#
# - Pushes to main and manual runs always run everything, so main is fully tested after every merge.
# - A pull request that changes only docs (Markdown, docs/, skills/, site/, LICENSE) builds nothing; lint and the source
#   compliance checks still run.
# - The reader shard builds only when the pull request changes something its tests use (READER_PATHS below).
#   When in doubt a path belongs there: a wrongly skipped shard is caught only after merging.
set -euo pipefail

EVENT=${EVENT:-}
SHARD=${SHARD:-}

decide() {
    echo "RUN_BUILD=$1"
    echo "CI scope ($SHARD): $2" >&2
    exit 0
}

[ "$EVENT" = "pull_request" ] || decide true "full run for a '$EVENT' event"

if ! changed=$(git diff --name-only HEAD^1 HEAD 2> /dev/null) || [ -z "$changed" ]; then
    decide true "couldn't list the changed files"
fi
echo "Changed files:" >&2
sed 's/^/  /' <<< "$changed" >&2

is_doc() {
    case "$1" in
        *.md | docs/* | skills/* | site/* | LICENSE) return 0 ;;
        *) return 1 ;;
    esac
}

# What the reader tests (LibraryOpenTests, ReaderSettingsTests, ReaderToolsTests, ReaderQATests) build and use.
is_reader_input() {
    # Files directly in App/: the app's entry point, environment, test books, Info.plist, and entitlements.
    # (A `case` pattern's `*` also matches `/`, so App/*.swift would match every file under App.)
    local inApp=${1#App/}
    if [ "$inApp" != "$1" ] && [ "${inApp#*/}" = "$inApp" ]; then return 0; fi
    case "$1" in
        # The library too: LibraryOpenTests opens books from it.
        App/Features/Reader/* | App/Features/Library/* | App/Resources/*) return 0 ;;
        UITests/Reader* | UITests/LibraryOpenTests.swift | UITests/AuditSupport.swift) return 0 ;;
        Packages/EreaderKit/Package.swift | Packages/EreaderKit/Package.resolved) return 0 ;;
        Packages/EreaderKit/Sources/Core/* | Packages/EreaderKit/Sources/Persistence/*) return 0 ;;
        Packages/EreaderKit/Sources/BookStorage/* | Packages/EreaderKit/Sources/EPUBMetadata/*) return 0 ;;
        Packages/EreaderKit/Sources/LibraryServices/*) return 0 ;;
        project.yml | Config/* | .github/workflows/* | scripts/*) return 0 ;;
        *) return 1 ;;
    esac
}

only_docs=true
reader=false
while IFS= read -r file; do
    [ -n "$file" ] || continue
    is_doc "$file" || only_docs=false
    if is_reader_input "$file"; then reader=true; fi
done <<< "$changed"

$only_docs && decide false "only docs changed"
if [ "$SHARD" = "reader" ] && ! $reader; then
    decide false "nothing the reader tests use changed"
fi
decide true "code changed"
