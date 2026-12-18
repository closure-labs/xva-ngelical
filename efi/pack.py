"""Pack x64 position-independent code and a tiny FAT16 firmware disk."""
from struct import pack_into as put
from pathlib import Path
code=Path("prime.bin").read_bytes()
assert len(code)<=1024
pe=bytearray(2048)
pe[:2]=b'MZ'
put('<I',pe,60,64)
put('<4sHHIIIHH',pe,64,b'PE\0\0',0x8664,2,0,0,0,240,0x2022)
put('<HBBIIIIIQII',pe,88,0x20b,0,0,1024,512,0,4096,4096,0,4096,512)
put('<IIIHHQQQQII',pe,144,12288,512,0,10,0,65536,4096,65536,4096,0,16)
put('<II',pe,240,8192,12)
put('<8sIIII12xI',pe,328,b'.text',len(code),4096,1024,512,0x60000020)
put('<8sIIII12xI',pe,368,b'.reloc',12,8192,512,1536,0x42000040)
pe[512:512+len(code)]=code
put('<IIHH',pe,1536,4096,12,0,0)
Path('BOOTX64.EFI').write_bytes(pe)
# 8 MiB MBR disk with an EFI System Partition starting at LBA 2048.
d=bytearray(8388608)
put('<I',d,440,0x5a45414c)
put('<B3sB3sII',d,446,128,b'\xfe\xff\xff',239,b'\xfe\xff\xff',2048,14336)
d[510:512]=b'\x55\xaa'
p=memoryview(d)[1048576:]
put('<3s8sHBHBHHBHHHII',p,0,b'\xeb\x3c\x90',b'MSDOS5.0',512,2,1,2,512,14336,248,28,63,255,2048,0)
put('<BBBI11s8s',p,36,128,0,41,0x5a434950,b'ZEALBOOT   ',b'FAT16   ')
p[510:512]=b'\x55\xaa'
for i in (1,29): put('<6H',p,i*512,65528,65535,65535,65535,5,65535)
def ent(o,name,c,s=0): put('<11sB14xHI',p,o,name,32 if s else 16,c,s)
r=57*512
ent(r,b'EFI        ',2)
for i in (2,3):
    x=89*512+(i-2)*1024
    ent(x,b'.          ',i)
    ent(x+32,b'..         ',0 if i==2 else 2)
    if i==2: ent(x+64,b'BOOT       ',3)
    else: ent(x+64,b'BOOTX64 EFI',4,len(pe))
p[93*512:97*512]=pe
Path('helper.img').write_bytes(d)
