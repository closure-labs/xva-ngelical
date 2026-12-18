// ZealOS on XCP-ng lab. Run only as a guest UEFI application.
// Targets QEMU ICH9 AHCI at 00:0b.0. No disk reads or writes.
#include <stdint.h>
typedef uint32_t U32;
typedef uint64_t U64;
typedef volatile U32 Reg;
typedef U64 (__attribute__((ms_abi)) *Call)(U64,U64,U64,U64);
#define NEXT 0x800000000000000eULL  // EFI_NOT_FOUND continues BootOrder

static inline U32 pci(U32 offset) {
    U32 val;
    __asm__ volatile("outl %0,%%dx" :: "a"(0x80005800u+offset), "d"(0xcf8));
    __asm__ volatile("inl %%dx,%0" : "=a"(val) : "d"(0xcfc));
    return val;
}

__attribute__((ms_abi,section(".entry")))
U64 entry(void *image, U64 *st) {
    (void)image;
    U64 *bs=(U64 *)st[12], *out=(U64 *)st[8];
    U64 page=0xffffffff;
    if (pci(0)!=0x29228086 || (pci(8)>>8)!=0x010601) return NEXT;
    U32 bar=pci(0x24)&~15u;
    if (!bar || bar==0xfffffff0) return NEXT;
    U32 command=pci(4);
    // Enable bus mastering and MMIO without changing the status word.
    __asm__ volatile("outw %w0,%%dx" :: "a"(command|6), "d"(0xcfc) : "memory");
    Reg *hba=(Reg *)(uintptr_t)bar;
    if ((hba[3]&3)!=3) return NEXT;
    if (((Call)bs[5])(1,4,1,(U64)&page)) return NEXT; // AllocateMaxAddress, BootServicesData
    hba[1] |= 0x80000000u;
    for (unsigned i=0;i<2;i++) {
        Reg *port=hba+64+32*i;
        if ((port[10]&15)!=3 || (port[6]&0xc011)) continue;
        U32 low=port[2], high=port[3];
        port[2]=(U32)page+i*256;
        port[3]=0;
        port[6]|=16; // PxCMD.FRE allows QEMU to receive its initial D2H FIS.
        for(unsigned n=0;n<10000 && port[9]==0xffffffff;n++) __asm__ volatile("pause");
        port[6]&=~16u;
        unsigned n=10000;
        while ((port[6]&0x4000) && --n) __asm__ volatile("pause");
        if (!n) return NEXT; // Keep the buffer allocated if DMA is still active.
        port[2]=low;
        port[3]=high;
    }
    ((Call)bs[6])(page,1,0,0);
    ((Call)out[1])((U64)out,(U64)(hba[73]==0x101 && hba[105]==0xeb140101 ?
        L"ZealOS SATA ready\r\n": L"Check SATA ports\r\n"),0,0);
    return NEXT;
}
