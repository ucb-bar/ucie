#!/usr/bin/env python3
"""Checks that every YAML file parses."""
import subprocess
import sys

import yaml

files = subprocess.run(["git", "ls-files", "*.yaml", "*.yml"], check=True,
                       capture_output=True, text=True).stdout.split()
failed = 0
for name in files:
    try:
        with open(name, encoding="utf-8") as file:
            list(yaml.safe_load_all(file))
    except yaml.YAMLError as error:
        failed += 1
        print(f"{name}: {error}")
print(f"{len(files)} files, {failed} failed")
sys.exit(failed > 0)
