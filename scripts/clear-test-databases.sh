#!/bin/bash
# Deletes the databases that earlier tests left behind.
#
# Each test gets a new database in the Mac's temporary folder, and SQLiteData never deletes them. Three days of random
# histories once left 178 GB. A test run may be going on beside this one, so whatever was written to in the last quarter of an
# hour stays. Atrium's real database is somewhere else.
set -euo pipefail

folder="$(getconf DARWIN_USER_TEMP_DIR)co.pointfree.SQLiteData"
[[ -d "$folder" ]] || exit 0
# Another run may delete a file first.
find "$folder" -type f -name '*.db*' -mmin +15 -delete 2>/dev/null || true
