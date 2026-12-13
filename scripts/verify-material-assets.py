#!/usr/bin/env python3

import json
import sys
from collections import Counter

database_file, minio_file = sys.argv[1:]


def read_json_lines(path):
    with open(path, encoding="utf-8") as file:
        return [
            json.loads(line)
            for line in file
            if line.strip()
        ]


assets = read_json_lines(database_file)
objects = read_json_lines(minio_file)

object_map = {}

for obj in objects:
    if obj.get("status") != "success":
        raise RuntimeError(f"MinIO listing failed: {obj}")

    if obj.get("type") == "file":
        object_map[obj["key"]] = obj["size"]

invalid = []
missing = []
size_mismatches = []
unknown_sizes = []

key_counts = Counter(
    asset["key"]
    for asset in assets
    if isinstance(asset["key"], str) and asset["key"].strip()
)

for asset in assets:
    key = asset["key"]

    if not isinstance(key, str) or not key.strip():
        invalid.append(asset)
        continue

    if key not in object_map:
        missing.append(asset)
        continue

    expected_size = asset["size"]
    actual_size = object_map[key]

    if expected_size is None:
        unknown_sizes.append(asset)
    elif expected_size != actual_size:
        size_mismatches.append(
            (key, expected_size, actual_size)
        )

duplicates = {
    key: count
    for key, count in key_counts.items()
    if count > 1
}

orphans = sorted(set(object_map) - set(key_counts))

print()
print("Asset integrity summary:")
print(f"  Database asset records: {len(assets)}")
print(f"  Unique referenced keys: {len(key_counts)}")
print(f"  MinIO objects:          {len(object_map)}")
print(f"  Missing references:     {len(missing)}")
print(f"  Invalid keys:           {len(invalid)}")
print(f"  Size mismatches:        {len(size_mismatches)}")
print(f"  Unknown expected sizes: {len(unknown_sizes)}")
print(f"  Duplicate keys:         {len(duplicates)}")
print(f"  Unreferenced objects:   {len(orphans)}")

if missing:
    print("\nMissing objects:")
    for asset in missing:
        print(f"  Asset {asset['id']}: {asset['key']}")

if invalid:
    print("\nInvalid storage keys:")
    for asset in invalid:
        print(f"  Asset {asset['id']}: {asset['key']!r}")

if size_mismatches:
    print("\nFile size mismatches:")
    for key, expected, actual in size_mismatches:
        print(f"  {key}")
        print(f"    Database: {expected} bytes")
        print(f"    MinIO:    {actual} bytes")

if duplicates:
    print("\nDuplicate references:")
    for key, count in sorted(duplicates.items()):
        print(f"  {key}: {count} references")

if orphans:
    print("\nUnreferenced objects:")
    for key in orphans:
        print(f"  {key}")

if missing or invalid or size_mismatches:
    print("\nERROR: Asset integrity verification failed.")
    sys.exit(1)

if duplicates or orphans or unknown_sizes:
    print("\nAsset integrity verification passed with warnings.")
else:
    print("\nAsset integrity verification passed.")
