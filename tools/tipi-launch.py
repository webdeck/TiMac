"""
Runs one of TIPI's scripts for the app's built-in TIPI, and ends it when the app goes away.

The sandbox doesn't let the app signal a child it has lost (after a crash, or Xcode's Stop),
and a leftover service would keep its port. So each child watches its own parent instead.

Usage: python3 launch.py <script.py>  (from the script's folder)
"""

import mimetypes
import os
import runpy
import sys
import threading
import time

# The sandbox lets mimetypes see /etc/apache2/mime.types but not open it, which made every
# static file in the web UI fail with a 500. The built-in table covers what TIPI serves.
mimetypes.knownfiles = []

parent = os.getppid()


def watch_parent():
    while os.getppid() == parent:
        time.sleep(1)
    os._exit(0)


threading.Thread(target=watch_parent, daemon=True).start()

script = sys.argv[1]
sys.argv = sys.argv[1:]
sys.path.insert(0, os.getcwd())
runpy.run_path(script, run_name="__main__")
