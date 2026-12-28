#!/bin/bash
# Writes the pictures of a folder into the log, small, one line of base64 each.
for file in "$1"/*.png; do
  small="$(mktemp).jpg"
  sips -Z 1300 -s format jpeg -s formatOptions 60 "$file" --out "$small" > /dev/null 2>&1 || continue
  echo "SHOT $(basename "$file" .png) $(base64 -i "$small" | tr -d '\n')"
done
