"""
Network partners for tools/tipi-xb/T1.b99, run by tools/test-tipi-xb.sh: a UDP echo on
127.0.0.1:9999 (PI.UDP) and a client for the TI's PI.TCP server on 127.0.0.1:8080.
Runs until killed. Usage: python3 partners.py <log file>
"""
import socket
import sys
import threading
import time

LOG = sys.argv[1]


def log(msg):
    with open(LOG, "a") as f:
        f.write(msg + "\n")


def udp_echo():
    s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    s.bind(("127.0.0.1", 9999))
    while True:
        data, addr = s.recvfrom(1024)
        log(f"udp got {data!r}")
        s.sendto(b"ECHO " + data, addr)


threading.Thread(target=udp_echo, daemon=True).start()
while True:
    try:
        c = socket.create_connection(("127.0.0.1", 8080), timeout=2)
    except OSError:
        time.sleep(0.5)
        continue
    c.sendall(b"HELLO TI\r\n")
    c.settimeout(60)
    try:
        log(f"tcp got {c.recv(1024)!r}")
    except OSError as e:
        log(f"tcp no reply: {e}")
    c.close()
