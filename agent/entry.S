/* ZealOS Call(image) enters with no arguments. The loader populates
 * seven 64-bit words at image + 8. All addresses below are PC relative. */
.section .entry,"ax",@progbits
.global xe_entry
xe_entry:
    jmp 1f
    .balign 8
args:
    .zero 56
1:
    push %rbp
    mov %rsp,%rbp
    pushfq
    push %rsi
    push %rdi
    push %r10
    push %r11
    cld
    and $-16,%rsp
    lea args(%rip),%rdi
    call xe_sample
    lea -40(%rbp),%rsp
    pop %r11
    pop %r10
    pop %rdi
    pop %rsi
    popfq
    pop %rbp
    ret
.section .note.GNU-stack,"",@progbits
