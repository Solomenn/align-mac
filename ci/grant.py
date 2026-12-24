# 测试用：在 GitHub 的 Mac 机器上直接往系统权限数据库里写记录，
# 给 AlignMac、WindowTabs 和测试工具打开"辅助功能""模拟鼠标""录屏"三项权限（需要 sudo）
import os
import sqlite3
import sys
import time

root = sys.argv[1]
deny = len(sys.argv) > 2     # 多给一个参数：AlignMac 记成"不允许"，用来测没有权限时的面板
clients = [
    "com.solomenn.alignmac",
    "com.solomenn.windowtabs",
    "/Applications/WindowTabs.app/Contents/MacOS/WindowTabs",
    f"{root}/build/Mouse",
    f"{root}/build/Ctl",
    "/bin/bash",
    "/bin/sh",
    "/usr/sbin/screencapture",
    "/usr/local/opt/runner/provisioner/provisioner",
    "/opt/hca/hosted-compute-agent",
]
services = ["kTCCServiceAccessibility", "kTCCServicePostEvent", "kTCCServiceScreenCapture"]
dbs = [
    "/Library/Application Support/com.apple.TCC/TCC.db",
    os.path.expanduser(f"~{os.environ.get('SUDO_USER', 'runner')}/Library/Application Support/com.apple.TCC/TCC.db"),
]

for db in dbs:
    if not os.path.exists(db):
        print("missing", db)
        continue
    con = sqlite3.connect(db)
    cols = [r[1] for r in con.execute("PRAGMA table_info(access)")]
    print(db, cols)
    for svc in services:
        for c in clients:
            values = {
                "service": svc, "client": c, "client_type": 1 if c.startswith("/") else 0,
                "auth_value": 0 if deny and c == "com.solomenn.alignmac" else 2, "auth_reason": 4, "auth_version": 1, "csreq": None, "policy_id": None,
                "indirect_object_identifier_type": 0, "indirect_object_identifier": "UNUSED",
                "indirect_object_code_identity": None, "flags": 0, "last_modified": int(time.time()),
                "pid": None, "pid_version": None, "boot_uuid": "UNUSED", "last_reminded": 0,
            }
            use = [k for k in cols if k in values]
            sql = f"INSERT OR REPLACE INTO access ({','.join(use)}) VALUES ({','.join('?' * len(use))})"
            try:
                con.execute(sql, [values[k] for k in use])
            except Exception as e:
                print("fail", svc, c, e)
    con.commit()
    con.close()
print("granted")
