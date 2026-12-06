#!/usr/bin/env bash
# Builds the books for the App Store screenshots into the folder given as $1 (P6.5).
#
# The books are Standard Ebooks editions, whose sources (text, covers, and all) are dedicated to the public domain
# (CC0): https://standardebooks.org/about#public-domain. Each one's src/ folder is a complete unzipped EPUB, so it's
# taken from GitHub with a shallow, sparse clone (src/ only; the full-size cover art stays behind) and zipped, with
# "mimetype" first and stored, as EPUB requires. Their download links aren't used: they are for readers, not scripts.
#
# Books in a subfolder go into a collection named after it (`-UITestImportFolder`, App/AppEnvironment.swift).
# Nothing is committed: the books are built fresh on each run of the App Store screenshots workflow.
set -euo pipefail

out="${1:?usage: scripts/screenshot-books.sh <output folder>}"
mkdir -p "$out"
out="$(cd "$out" && pwd)"

# build <repository> [collection]
build() {
  local repo="$1" folder="$out${2:+/$2}" work
  mkdir -p "$folder"
  work="$(mktemp -d)"
  git clone --quiet --depth 1 --filter=blob:none --sparse "https://github.com/standardebooks/$repo.git" "$work"
  git -C "$work" sparse-checkout set src
  (
    cd "$work/src"
    zip -q -X -0 "$folder/$repo.epub" mimetype
    zip -q -X -r -9 "$folder/$repo.epub" META-INF epub
  )
  rm -rf "$work"
  echo "Built $repo${2:+ (in $2)}"
}

build herman-melville_moby-dick
build arthur-conan-doyle_the-hound-of-the-baskervilles
build h-g-wells_the-time-machine
build robert-louis-stevenson_treasure-island
build emily-bronte_wuthering-heights
build edith-wharton_the-age-of-innocence
build lewis-carroll_alices-adventures-in-wonderland
build l-frank-baum_the-wonderful-wizard-of-oz
build l-frank-baum_the-marvelous-land-of-oz
build jane-austen_pride-and-prejudice Favourites
build charlotte-bronte_jane-eyre Favourites
build f-scott-fitzgerald_the-great-gatsby Favourites
build mary-shelley_frankenstein Gothic
build bram-stoker_dracula Gothic
build oscar-wilde_the-picture-of-dorian-gray Gothic
