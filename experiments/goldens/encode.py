"""Write a canonical PNG from bottom-first RGBA8 pixels on standard input."""
import sys
from pathlib import Path

from png import save

width, height, output = sys.argv[1:]
save(Path(output), int(width), int(height), sys.stdin.buffer.read())
