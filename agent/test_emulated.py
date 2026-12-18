#!/usr/bin/env python3
"""Run the release binary under Unicorn with a simulated Xen HVM interface.

Install unicorn==2.1.4 in a local development environment and run
python3 test_emulated.py /path/to/XEN.BIN. No host hypercalls are executed.
"""
from pathlib import Path
from struct import pack, unpack
import sys

from unicorn import Uc, UC_ARCH_X86, UC_MODE_64, UC_HOOK_CODE, UC_HOOK_INSN, UC_HOOK_MEM_READ
from unicorn import x86_const as x86


CODE, STRING, HCALL = 0x200018, 0x310000, 0x320000
STACK, STOP = 0x400000, 0x500000
ALIAS, GPA = 0x140000000, 0xFEFFC000
PORT = 47
MASK = 0xFFFFFFFF
XEN = 0x40000000
NAME = b"ZealOS V2.03.122"
TOTAL, FREE = 910123, 456789
HEARTBEAT = b"data/service/zealous/heartbeat"
# (return status, failed step)
CASES = {
    "normal": (0, 0), "viridian": (0, 0), "fragmented": (0, 0),
    "no-xen": (1, 0), "no-page": (2, 0), "no-port": (3, 0),
    "high-pfn": (4, 0), "busy": (5, 1), "offline": (5, 1),
    "failed-notify": (6, 1), "wrong-id": (8, 1), "oversize": (8, 1),
    "denied": (9, 1), "mismatch": (10, 11), "bad-sample": (11, 0),
}


class Xen:
    """Provide only the Xen operations needed to publish guest metrics."""

    def __init__(self, image, case):
        self.case = case
        # With Viridian the CPUID and MSR bases move by different offsets.
        self.base = XEN + (0x100 if case == "viridian" else 0)
        self.msr = XEN + (0x200 if case == "viridian" else 0)
        self.ring = GPA
        self.writes = {}
        self.requests = []
        self.pending = []
        self.notifications = 0
        self.msr_written = False
        self.cpu = u = Uc(UC_ARCH_X86, UC_MODE_64)
        u.mem_map(CODE & ~4095, (len(image) + 24 + 4095) & ~4095)
        u.mem_write(CODE, image)
        for addr in (STRING, HCALL, self.ring, STOP):
            u.mem_map(addr, 4096)
        u.mem_map(STACK, 65536)
        u.mem_write(STRING, NAME + b"\0")
        # Both counter pairs wrap 32 bits in the middle of their first header.
        idx = MASK - 7
        u.mem_write(self.ring + 2048, pack("<4I", idx, idx + (case == "busy"), idx, idx))
        if case == "offline":
            u.mem_write(self.ring + 2068, pack("<I", 1))
        if case == "fragmented":
            u.hook_add(UC_HOOK_MEM_READ, self.advance, begin=GPA + 2060, end=GPA + 2063)
        u.hook_add(UC_HOOK_INSN, self.cpuid, aux1=x86.UC_X86_INS_CPUID)
        # Trap WRMSR only at its instruction address, without modifying the image.
        pos = image.find(b"\x0f\x30")
        while pos >= 0:
            u.hook_add(UC_HOOK_CODE, self.wrmsr, begin=CODE + pos, end=CODE + pos)
            pos = image.find(b"\x0f\x30", pos + 1)

    def cpuid(self, u, _):
        leaf = u.reg_read(x86.UC_X86_REG_EAX)
        ret = (0, 0, 0, 0)
        if leaf == 1:
            ret = (0, 0, 1 << 31, 0)
        elif leaf == XEN and self.case == "viridian":
            ret = (XEN + 6, *unpack("<3I", b"Microsoft Hv"))
        elif self.case != "no-xen":
            if leaf == self.base:
                ret = (self.base + 4, *unpack("<3I", b"XenVMMXenVMM"))
            elif leaf == self.base + 1:
                ret = (0x40011, 0, 0, 0)
            elif leaf == self.base + 2:
                ret = (1, self.msr, 0, 0)
        for reg, val in zip(("RAX", "RBX", "RCX", "RDX"), ret):
            u.reg_write(getattr(x86, "UC_X86_REG_" + reg), val)
        return True

    def wrmsr(self, u, pc, size, _):
        assert self.case != "no-xen" and size == 2
        assert u.reg_read(x86.UC_X86_REG_ECX) == self.msr
        assert u.reg_read(x86.UC_X86_REG_EAX) == HCALL
        assert u.reg_read(x86.UC_X86_REG_EDX) == 0
        if not self.msr_written and self.case != "no-page":
            for op in (32, 34):
                start = HCALL + 32 * op
                # MOV EAX,op ; NOP (our Xen trap) ; RET
                u.mem_write(start, b"\xb8" + pack("<I", op) + b"\x90\xc3")
                u.hook_add(UC_HOOK_CODE, self.trap, begin=start + 5, end=start + 5)
        self.msr_written = True
        u.reg_write(x86.UC_X86_REG_RIP, pc + size)

    def trap(self, u, pc, size, _):
        op = u.reg_read(x86.UC_X86_REG_RAX)
        cmd = u.reg_read(x86.UC_X86_REG_RDI)
        ptr = u.reg_read(x86.UC_X86_REG_RSI)
        rc = 0
        if op == 34:  # HVMOP_get_param
            assert cmd == 1
            dom, pad, idx = unpack("<HHI", u.mem_read(ptr, 8))
            assert dom == 0x7FF0 and not pad
            value = {1: 1 << 20 if self.case == "high-pfn" else GPA >> 12,
                     2: 0 if self.case == "no-port" else PORT}[idx]
            u.mem_write(ptr + 8, pack("<Q", value))
        else:  # EVTCHNOP_send
            assert op == 32 and cmd == 4
            assert unpack("<I", u.mem_read(ptr, 4)) == (PORT,)
            self.notifications += 1
            if self.case == "failed-notify":
                rc = -1
            else:
                self.notify()
        # Xen may overwrite the parameter registers.
        for reg in (x86.UC_X86_REG_RDI, x86.UC_X86_REG_RSI):
            u.reg_write(reg, 0xDEAD)
        u.reg_write(x86.UC_X86_REG_RAX, rc)

    def indices(self):
        return unpack("<4I", self.cpu.mem_read(self.ring + 2048, 16))

    def advance(self, u, access, addr, size, value, _):
        # Each guest poll makes another fragment visible to the consumer.
        if self.pending:
            u.mem_write(addr, pack("<I", self.pending.pop(0)))

    def notify(self):
        u = self.cpu
        req_c, req_p, rsp_c, rsp_p = self.indices()
        if req_c == req_p:
            return
        assert rsp_c == rsp_p and self.case != "busy"
        size = (req_p - req_c) & MASK
        assert 16 <= size <= 1024
        buf = u.mem_read(self.ring, 1024)
        start = req_c % 1024
        msg = bytes((buf + buf)[start:start + size])
        op, rid, tid, length = unpack("<4I", msg[:16])
        assert tid == 0 and length == size - 16
        key, value = msg[16:].split(b"\0", 1)
        assert key.startswith(b"data/")
        assert b".." not in key and b"\0" not in value
        self.requests.append((op, key))
        if self.case == "denied":
            op, result = 16, b"EACCES\0"
        elif op == 11:  # XS_WRITE
            self.writes[key] = value
            result = b"OK\0"
        else:  # XS_READ
            assert op == 2 and not value
            result = self.writes[key]
            if key == HEARTBEAT and self.case == "mismatch":
                result = b"0"
        if self.case == "wrong-id":
            rid ^= 1
        n = 4097 if self.case == "oversize" else len(result)
        reply = pack("<4I", op, rid, tid, n) + result
        for i, byte in enumerate(reply):
            u.mem_write(self.ring + 1024 + (rsp_p + i) % 1024, bytes([byte]))
        u.mem_write(self.ring + 2048, pack("<I", req_p))
        if self.case == "fragmented":
            self.pending = [(rsp_p + n) & MASK for n in (7, 16, len(reply))]
        else:
            u.mem_write(self.ring + 2060, pack("<I", (rsp_p + len(reply)) & MASK))

    def run(self, seq=1):
        u = self.cpu
        # Simulate the ZealC Call() stack with both possible 16-byte alignments.
        rsp = STACK + 65536 - (8 if seq == 1 else 16)
        u.mem_write(rsp, pack("<Q", STOP))
        u.reg_write(x86.UC_X86_REG_RSP, rsp)
        u.reg_write(x86.UC_X86_REG_RAX, CODE)
        saved = ("RBX", "RBP", "RSI", "RDI", "R10", "R11", "R12", "R13", "R14", "R15")
        for i, reg in enumerate(saved):
            u.reg_write(getattr(x86, "UC_X86_REG_" + reg), 0x87650000 + i)
        free = TOTAL + 1 if self.case == "bad-sample" else FREE - seq
        u.mem_write(CODE + 8, pack("<7Q", STRING, TOTAL, free, HCALL, ALIAS, seq, 0))
        self.requests.clear()
        self.notifications = 0
        u.emu_start(CODE, STOP, count=1000000)
        assert u.reg_read(x86.UC_X86_REG_RIP) == STOP, "no return within instruction budget"
        assert u.reg_read(x86.UC_X86_REG_RSP) == rsp + 8
        status = u.reg_read(x86.UC_X86_REG_RAX)
        for i, reg in enumerate(saved):
            assert u.reg_read(getattr(x86, "UC_X86_REG_" + reg)) == 0x87650000 + i, reg
        stage, = unpack("<Q", u.mem_read(CODE + 56, 8))
        assert (status, stage) == CASES[self.case], (self.case, status, stage)
        if not status:
            assert self.writes == {
                b"data/os_distro": b"ZealOS", b"data/os_name": NAME,
                b"data/os_majorver": b"2", b"data/os_minorver": b"03",
                b"data/os_uname": b"2.03.122",
                b"data/meminfo_total": str(TOTAL).encode(),
                b"data/meminfo_free": str(free).encode(),
                b"data/service/zealous/version": b"0.1.0",
                HEARTBEAT: str(seq).encode(),
            }
            assert len(self.requests) == (11 if seq == 1 else 3)
            assert self.requests[-2:] == [(11, HEARTBEAT), (2, HEARTBEAT)]
            if seq == 1:
                assert (2, b"data/os_name") in self.requests
            assert self.notifications == 2 * len(self.requests)
            req_c, req_p, rsp_c, rsp_p = self.indices()
            assert req_c == req_p and rsp_c == rsp_p
        elif status in (1, 2, 3, 4, 5, 11):
            assert not self.notifications and not self.writes
        else:
            assert self.notifications


if __name__ == "__main__":
    if not __debug__:
        raise SystemExit("Enable Python assertions for the emulator test")
    if len(sys.argv) != 2:
        raise SystemExit("Usage: python3 test_emulated.py /path/to/XEN.BIN")
    binary = Path(sys.argv[1]).read_bytes()
    for case, (expected, _) in CASES.items():
        xen = Xen(binary, case)
        xen.run()
        if expected == 0:
            xen.run(2)
        print("Emulated Xen HVM passed", case)
