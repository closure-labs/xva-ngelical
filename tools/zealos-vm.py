#!/usr/bin/env python3
"""Install the pinned ZealOS release or test a raw disk on an isolated QEMU.

Uses only Python's standard library, qemu-system-x86_64, qemu-img and plain
UEFI firmware. Run on a build machine. No KVM, network or host mounts needed.
Set ZEALOUS_OVMF_DIR to select the directory with the plain OVMF 4M pair.
"""
import argparse
import hashlib
import json
import os
from pathlib import Path
import re
import select
import shutil
import struct
import subprocess
import tempfile
import time
import zlib

SIZE = 2 * 1024**3
VERSION = '2.03.122'
ISO_HASH = 'b6d2d5f3e553312acde220b926e3e641464c60cfad1add71568c5583537b3ef6'
MOTTOS = ('Divine Intellect Inside', 'Modern Innovation', 'Programming Enlightenment',
          'LoseThos Resurrected', 'Unrestricted Potential', 'Ring-0 64-Bit Operating System',
          'Simplicity Perfected')
FIRMWARE = [
    ('/usr/share/OVMF/OVMF_CODE_4M.fd', '/usr/share/OVMF/OVMF_VARS_4M.fd'),
    ('/usr/share/qemu/edk2-x86_64-code.fd', '/usr/share/qemu/edk2-i386-vars.fd'),
]

# ZealOS public-domain src/Kernel/FontStd.ZC, ASCII 32..126 as little-endian
# rows. The 1024x768 desktop uses these exact glyphs, with variable colors.
GLYPHS = """
0000000000000000 0c1e1e0c0c000c00 3636120000000000 36367f367f363600 187e0b3e683f0c00 006333180c666300
1c361c6e3b336e00 0c0c040000000000 180c0606060c1800 060c1818180c0600 00361c7f1c360000 000c0c3f3f0c0c00
000000000c0c0c06 0000007f7f000000 00000000000c0c00 6030180c06030100 1e21312925231e00 0406040404041f00
1e21100804023f00 1e21201c20211e00 181412113f101000 3f011f2020211e00 1c02011f21211e00 1f10080402020200
1e21211e21211e00 1e21213e20100e00 000c0c00000c0c00 000c0c00000c0c06 180c0603060c1800 003f3f003f3f0000
060c1830180c0600 1e3330180c000c00 3e637b6b7b037e00 1e21213f21212100 1f21211f21211f00 1e21010101211e00
1f21212121211f00 3f01011f01013f00 3f01011f01010100 1e21013921213e00 2121213f21212100 1f04040404041f00
3f08080808090600 2111090709112100 0101010101013f00 63775d4941414100 2123252931212100 3e41414141413e00
1f21211f01010100 1e21212931192e00 1f21211f11212100 1e21011e20211e00 1f04040404040400 2121212121211e00
2121212121120c00 414141495d776300 2121120c12212100 1111110e04040400 3f20100c02013f00 3e06060606063e00
03060c1830604000 1f18181818181f00 081c362200000000 000000000000ff00 0c18300000000000 00001e203e213e00
01011f2121211f00 00001e0101011e00 20203e2121213e00 00001e213f013e00 1c02021f02020200 00003e21213e201e
01011f2121212100 0004000604040400 0004000604040403 0101110907091100 0604040404040e00 0000374949494100
00001f2121212100 00001e2121211e00 00003e42423e0202 00003e21213e2060 00001a2602020200 00003e011e201f00
04041f0404041800 0000212121213e00 0000212121120c00 0000414949493600 000021120c122100 00002121213e201e
00003f100c023f00 3018180e18183000 1818181818181800 0c18187018180c00 0000466b31000000
""".split()
FONT = {bytes((row >> bit) & 1 for row in bytes.fromhex(g) for bit in range(8)): chr(n)
        for n, g in enumerate(GLYPHS, 32)}
MASKS = [bytes(i != bg for i in range(256)) for bg in range(256)]


def digest(path):
    h = hashlib.sha256()
    with path.open('rb') as f:
        for chunk in iter(lambda: f.read(1024 * 1024), b''):
            h.update(chunk)
    return h.hexdigest()


def decode(rgb, w, h):
    # In the standard font the bottom right pixel always has background
    # color. Use whichever RGB component provides contrast for this cell.
    channels = [rgb[i::3] for i in range(3)]
    lines = []
    for top in range(0, (h - 7) * w, 8 * w):
        row = []
        for left in range(top, top + w - 7, 8):
            for plane in channels:
                cell = b''.join(plane[p:p+8] for p in range(left, left + 8*w, w))
                ch = FONT.get(cell.translate(MASKS[cell[-1]]), '?')
                if ch != ' ':
                    break
            row.append(ch)
        lines.append(''.join(row).rstrip())
    return '\n'.join(lines)


def png(w, h, rgb):
    def chunk(kind, data):
        return (struct.pack('>I', len(data)) + kind + data +
                struct.pack('>I', zlib.crc32(kind + data)))
    raw = b''.join(b'\0' + rgb[i:i+3*w] for i in range(0, len(rgb), 3*w))
    return (b'\x89PNG\r\n\x1a\n' +
            chunk(b'IHDR', struct.pack('>IIBBBBB', w, h, 8, 2, 0, 0, 0)) +
            chunk(b'IDAT', zlib.compress(raw)) + chunk(b'IEND', b''))


class Console:
    """Bounded QMP connection over private pipes. Only fixed commands below."""
    def __init__(self, proc, work, evidence, mode, version):
        self.proc, self.work = proc, work
        self.evidence, self.mode = evidence, mode
        self.buffer = b''
        self.frame = None
        self.version = re.compile(r'OS:V' + re.escape(version) + r'(?![.0-9])')
        self.deadline = time.monotonic() + 600

    def receive(self):
        end = min(self.deadline, time.monotonic() + 15)
        while b'\n' not in self.buffer:
            remaining = end - time.monotonic()
            if remaining <= 0 or not select.select([self.proc.stdout], [], [], remaining)[0]:
                raise TimeoutError('QEMU monitor timed out')
            block = os.read(self.proc.stdout.fileno(), 8192)
            if not block:
                raise RuntimeError('QEMU exited unexpectedly')
            self.buffer += block
        line, self.buffer = self.buffer.split(b'\n', 1)
        return json.loads(line)

    def qmp(self, command, **args):
        msg = {'execute': command, 'arguments': args}
        self.proc.stdin.write(json.dumps(msg).encode() + b'\n')
        self.proc.stdin.flush()
        while True:
            response = self.receive()
            if 'error' in response:
                raise RuntimeError(response['error'])
            if 'return' in response:
                return response['return']

    def screen(self):
        self.qmp('screendump', filename='screen.ppm')
        buf = (self.work / 'screen.ppm').read_bytes()
        header = re.match(rb'P6\s+(\d+)\s+(\d+)\s+255\n', buf)
        if not header:
            raise RuntimeError('Expected a QEMU PPM screenshot')
        w, h = map(int, header.groups())
        pixels = buf[header.end():]
        if len(pixels) != w * h * 3:
            raise RuntimeError('Truncated screenshot')
        self.frame = w, h, pixels
        return decode(pixels, w, h) if (w, h) == (1024, 768) else ''

    def save(self, step):
        path = self.evidence / f'{self.mode}-{step}.png'
        # Replace old screenshots without following existing links.
        with tempfile.TemporaryDirectory(dir=self.evidence) as folder:
            image = Path(folder) / 'frame.png'
            image.write_bytes(png(*self.frame))
            image.replace(path)
        print(f'Saved {path}', flush=True)

    def wait(self, name, ready, timeout=90):
        print(f'Waiting for {name}', flush=True)
        end = min(self.deadline, time.monotonic() + timeout)
        while time.monotonic() < end:
            text = self.screen()
            # HomeSys starts ZSplash asynchronously. It waits for a key and
            # displays a random motto over what would otherwise be the prompt.
            if 'MENU' not in text and any(m in text for m in MOTTOS):
                self.key('spc')
            elif ready(text):
                return text
            time.sleep(0.65)
        raise TimeoutError(f'Timed out waiting for {name}')

    def key(self, *codes):
        self.qmp('send-key', keys=[{'type': 'qcode', 'data': c} for c in codes],
                 **{'hold-time': 70})
        time.sleep(0.18)

    def type_line(self, line):
        keys = {'.': ['dot'], '_': ['shift', 'minus'], '=': ['equal'],
                '+': ['shift', 'equal'], ';': ['semicolon']}
        # A busy live CD can drop consecutive key events while it indexes
        # files. Only submit a complete, echoed command at a shell prompt.
        # The installed desktop has two prompts and a previous Cd; command.
        prompt = 'T:/Home>' if self.mode == 'install' else 'C:/Home>'
        pattern = re.compile(re.escape(prompt) + r'([a-zA-Z0-9_.+=;:\-]{0,48})(?=  )')
        pending = line
        for attempt in range(4):
            for c in pending:
                self.key(*keys.get(c, ['shift', c.lower()] if c.isupper() else [c]))
            try:
                self.wait('exact terminal input', lambda s: line in pattern.findall(s), 5)
            except TimeoutError:
                echoes = pattern.findall(self.screen())
                typed = [s for s in echoes if s]
                if attempt == 3 or not echoes or len(typed) > 1:
                    raise
                actual = typed[0] if typed else ''
                start = len(os.path.commonprefix((actual, line)))
                print(f'Retrying terminal input from character {start + 1}', flush=True)
                for _ in actual[start:]:
                    self.key('backspace')
                pending = line[start:]
                continue
            self.key('ret')
            return


def defer_redraw(vm, seconds):
    # TCG can spend nearly all CPU time redrawing the desktop on each
    # filesystem call. Delay the next refresh using a live CD terminal.
    # This changes only the in-memory window manager, never the installer.
    vm.key('ctrl', 'alt', 't')
    vm.wait('temporary live CD terminal', lambda s: re.search(r'T:/Home> +', s))
    delay = f'winmgr.ideal_refresh_tS=tS+{seconds};'
    vm.type_line(delay)
    vm.wait('temporary terminal result', lambda s: delay in s and
            'ansf=' in s.split(delay)[-1], 160)
    vm.key('ctrl', 'alt', 'x')


def installation_complete(screen):
    # The installer is in the leftmost tiled window. Its status can span
    # two rows at different word boundaries when other windows are open.
    rows = [row[1:].split('?', 1)[0].strip() for row in screen.splitlines() if row.startswith('?')]
    messages = ' '.join(rows)
    return 'Reboot Now' in messages and all(
        f'{letter}:/ drive added as a Limine.CONF menu entry.' in messages for letter in 'CD')


def install(vm):
    vm.wait('ZealOS live CD', lambda s: 'Install onto hard drive' in s and
            vm.version.search(s), 150)
    vm.save('live')
    # AutoComplete indexes the ISO in the background. Finish this before
    # answering the wizard to avoid the startup splash stealing keyboard focus.
    defer_redraw(vm, 15)
    vm.wait('live CD prompt', lambda s: 'Install onto hard drive' in s)
    vm.key('y')
    question = 'or create new Installation'
    screen = vm.wait('installation choice', lambda s: question in s or
                     'similar virtual machine' in s)
    if question not in screen:
        vm.key('y')
        vm.wait('installation choice', lambda s: question in s)
    vm.key('i')
    # The instructions editor can take focus briefly while windows tile.
    # Retry only for the same still-empty prompt, never during copying.
    time.sleep(2)
    if re.search(r'or create new Installation\? \(U/I\): {3,}', vm.screen()):
        vm.key('i')
    vm.wait('stock installer copying to C', lambda s: 'Copying T:/' in s and 'C:/' in s, 150)
    vm.save('copy')
    defer_redraw(vm, 60)
    vm.wait('completed C and D installation', installation_complete, 120)
    vm.save('complete')


def test(vm):
    vm.wait('installed ZealOS desktop', lambda s: vm.version.search(s) and
            'Tips of the Day' in s and s.count('C:/Home>') >= 3, 240)
    vm.save('desktop')
    vm.type_line('DriveRep;')
    vm.wait('C and D on AHCI port zero', lambda s: 'C:/Home>DriveRep;' in s and
            'Defined Drives:' in s and all(
                re.search(rf'{letter} FAT32 +ATA +SATA Port: 00', s) for letter in 'CD')
            and 'C:/Home>' in s.split('Defined Drives:')[-1])
    vm.save('drives')


def run(work, evidence, installing, version):
    custom = os.environ.get('ZEALOUS_OVMF_DIR')
    choices = FIRMWARE
    if custom:
        choices = [(Path(custom) / 'OVMF_CODE_4M.fd', Path(custom) / 'OVMF_VARS_4M.fd')]
    for code, template in choices:
        if Path(code).is_file() and Path(template).is_file():
            break
    else:
        raise FileNotFoundError('Install plain x86-64 OVMF firmware')
    print(f'Using {code} and fresh variables from {template}', flush=True)
    (work / 'code.fd').symlink_to(Path(code).resolve(strict=True))
    shutil.copyfile(template, work / 'vars.fd')
    mode = 'install' if installing else 'test'
    disk = 'system.img,format=raw' if installing else 'overlay.qcow2,format=qcow2'
    cd = ',file=zeal.iso,format=raw' if installing else ''
    cmd = ['qemu-system-x86_64', '-machine', 'q35', '-accel', 'tcg', '-cpu', 'max',
           '-smp', '1', '-m', '1024', '-nodefaults', '-no-user-config', '-nic', 'none',
           '-display', 'none', '-device', 'VGA,vgamem_mb=16', '-no-reboot',
           '-qmp', 'stdio', '-monitor', 'none', '-serial', 'file:serial.log',
           '-drive', 'if=pflash,format=raw,readonly=on,file=code.fd',
           '-drive', 'if=pflash,format=raw,file=vars.fd',
           '-drive', f'if=none,id=hd,file={disk}',
           '-device', 'ide-hd,drive=hd,bus=ide.0,unit=0',
           '-drive', f'if=none,id=dvd,media=cdrom,readonly=on{cd}',
           '-device', 'ide-cd,drive=dvd,bus=ide.1,unit=0']
    with subprocess.Popen(cmd, cwd=work, stdin=subprocess.PIPE, stdout=subprocess.PIPE) as proc:
        vm = Console(proc, work, evidence, mode, version)
        try:
            if 'QMP' not in vm.receive():
                raise RuntimeError('Missing QMP greeting')
            vm.qmp('qmp_capabilities')
            (install if installing else test)(vm)
            vm.qmp('quit')
            if proc.wait(timeout=20):
                raise RuntimeError('QEMU failed to shut down cleanly')
        except BaseException:
            if vm.frame:
                vm.save('failure')
            raise
        finally:
            if proc.poll() is None:
                proc.kill()


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    actions = parser.add_subparsers(dest='mode', required=True)
    for mode in ('install', 'test'):
        action = actions.add_parser(mode)
        action.add_argument('--disk', type=Path, required=True)
        action.add_argument('--evidence', type=Path, required=True)
        action.add_argument('--version', default=VERSION, help='expected ZealOS desktop version')
        if mode == 'install':
            action.add_argument('--iso', type=Path, required=True)
            action.add_argument('--iso-sha256', default=ISO_HASH, help='trusted installer digest')
    args = parser.parse_args()
    installing = args.mode == 'install'
    if not re.fullmatch(r'[0-9]+(?:\.[0-9]+){2}', args.version):
        parser.error('expected a numeric version such as 2.03.122')
    if installing:
        if args.disk.exists() or args.disk.is_symlink():
            parser.error('the output disk must not already exist')
        if not args.iso.is_file() or digest(args.iso) != args.iso_sha256.lower():
            parser.error('expected the pinned ZealOS UEFI ISO')
    elif not args.disk.is_file() or args.disk.stat().st_size != SIZE:
        parser.error('expected a 2 GiB raw test disk')
    args.evidence.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(dir=args.disk.parent if installing else None) as tmp:
        work = Path(tmp).resolve()
        if installing:
            (work / 'zeal.iso').symlink_to(args.iso.resolve(strict=True))
            with (work / 'system.img').open('xb') as f:
                f.truncate(SIZE)
            run(work, args.evidence, True, args.version)
            # Publish only after clean shutdown. A hard link cannot overwrite
            # an existing output or follow a symlink created during the run.
            os.link(work / 'system.img', args.disk)
        else:
            original = digest(args.disk)
            (work / 'source.img').symlink_to(args.disk.resolve(strict=True))
            subprocess.run(['qemu-img', 'create', '-f', 'qcow2', '-F', 'raw', '-b',
                            'source.img', 'overlay.qcow2'], cwd=work, check=True, timeout=20)
            run(work, args.evidence, False, args.version)
            if digest(args.disk) != original:
                raise RuntimeError('test modified the raw input')
    print(f'{args.mode} passed', flush=True)


if __name__ == '__main__':
    main()
