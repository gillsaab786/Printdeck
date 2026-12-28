"""A printer that takes commands but never acknowledges them. Prints how many it was sent."""
import socket, subprocess, sys, time

def commands(qos, program):
    server = socket.create_server(("127.0.0.1", 18883))
    child = subprocess.Popen([program, qos])
    server.settimeout(20)
    conn, _ = server.accept()
    conn.settimeout(1)
    data, count, end = b"", 0, time.time() + 21
    while time.time() < end:
        try:
            chunk = conn.recv(4096)
            if not chunk: break
            data += chunk
        except TimeoutError:
            continue
        while len(data) >= 2:
            size, shift, i = 0, 0, 1
            while True:
                size |= (data[i] & 127) << shift
                shift += 7; i += 1
                if not data[i - 1] & 128: break
            if len(data) < i + size: break
            kind, data = data[0] >> 4, data[i + size:]
            if kind == 1: conn.sendall(b"\x20\x02\x00\x00")   # connected
            if kind == 3: count += 1                          # a command
            if kind == 12: conn.sendall(b"\xd0\x00")
    child.kill(); child.wait(); conn.close(); server.close()
    return count

old, new = commands("1", sys.argv[1]), commands("0", sys.argv[1])
print(f"One start command, app open for 20 s: the old way sent it {old} times, the new way {new} time(s)")
sys.exit(0 if new == 1 and old > 1 else 1)
