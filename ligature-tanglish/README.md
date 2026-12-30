# Tanglish word list for Ligature (optional)

For people who type with **Ligature**, the swipe keyboard for KOReader: a Tamil
word list in English letters (Tanglish), so that song words like *yesuvin*,
*naamam* or *sthoathiram* come up as you swipe, for searching songs.

## Install

1. Download `ligature-tanglish.zip` from this plugin's
   [latest release](https://github.com/JebinMatthew25/christiansongs.koplugin/releases/latest).
2. Unzip it into your `koreader` folder: it adds `swype/dictionaries/ta-latn/`
   (on a Kindle: `/mnt/us/koreader/swype/dictionaries/ta-latn/`).
3. Restart KOReader: Ligature finds it as **Tamil (Tanglish)**.

Christian Songs works without it; only Ligature uses it.

## What it is

Words and how often they occur, counted from the romanized lyrics of
[Open Christian Songs](https://github.com/JebinMatthew25/open-christian-songs)
(simpler spellings such as *e* for *ae* added at half weight), built with
Ligature's `tools/build_dictionary.py`. No lyrics. `manifest.tsv` holds the
files' checksums, so keep the files as they are.
