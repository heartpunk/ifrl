"""A parent-only coverage measurement cannot observe the child's branches."""

import subprocess
import sys
from pathlib import Path

subprocess.run([sys.executable, str(Path(__file__).with_name("coverage_child.py"))], check=True)
