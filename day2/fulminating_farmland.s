# Day 2: Fulminating Farmland, x86-64 Linux, GNU as Intel syntax.
# Build: clang -nostdlib -no-pie fulminating_farmland.s -o fulminating_farmland
# Run:   ./fulminating_farmland < input.txt

.intel_syntax noprefix
.equ SYS_read,  0
.equ SYS_write, 1
.equ SYS_exit, 60
.equ EINTR,     4
.equ BUFFER_SIZE, 65536
.equ AVX_POPCNT, (1 << 23) | (1 << 27) | (1 << 28)

.section .rodata
# Ranks of a through z in waypoint order; 255 marks an invalid instruction
scalar_ranks:
    .byte 255, 4, 255, 255, 255, 255, 3, 255, 255, 255, 255, 255, 255
    .byte 255, 1, 255, 255, 0, 255, 255, 255, 5, 255, 255, 2, 255

.balign 16
nibble_ranks:
    .byte 0, 0, 4, 0, 0, 0, 5, 3, 0, 2, 0, 0, 0, 0, 0, 1
rank_colors:
    .ascii "roygbv"
    .zero 10
red:
    .byte 'r'
one:
    .byte 1

invalid_msg: .ascii "error: expected roygbv instructions\n"
.equ invalid_len, . - invalid_msg
overflow_msg: .ascii "error: distance exceeds 64 bits\n"
.equ overflow_len, . - overflow_msg
io_msg: .ascii "error: input/output failure\n"
.equ io_len, . - io_msg

.section .bss
.balign 64
input_buffer: .skip BUFFER_SIZE
output_buffer: .skip 42

.section .text
.global _start
.type _start, @function
_start:
    xor r14d, r14d
    # Check CPU and OS support before entering the AVX2 path.
    xor eax, eax
    cpuid
    cmp eax, 7
    jb .Linit
    mov eax, 1
    cpuid
    and ecx, AVX_POPCNT                 # POPCNT, OSXSAVE, and AVX.
    cmp ecx, AVX_POPCNT
    jne .Linit
    xor ecx, ecx
    xgetbv
    and eax, 6                          # OS saves XMM and YMM state.
    cmp eax, 6
    jne .Linit
    mov eax, 7
    xor ecx, ecx
    cpuid
    bt ebx, 5
    setc r14b                           # AVX2.

.Linit:
    lea rbx, [rip + scalar_ranks]
    xor r12d, r12d
    xor r13d, r13d
    xor ebp, ebp
    mov r15d, 255

.Lread:
    mov eax, SYS_read
    xor edi, edi
    lea rsi, [rip + input_buffer]
    mov edx, BUFFER_SIZE
    syscall
    cmp rax, -EINTR
    je .Lread
    test rax, rax
    js .Lio_error
    jz .Lfinish

    mov r8, rsi
    lea r9, [r8 + rax]
    xor r10d, r10d
    xor r11d, r11d
    cmp eax, 32
    jb .Lscalar
    test r14d, r14d
    jz .Lscalar

    vbroadcasti128 ymm3, xmmword ptr [rip + nibble_ranks]
    vbroadcasti128 ymm4, xmmword ptr [rip + rank_colors]
    vpbroadcastb ymm5, byte ptr [rip + red]
    vpbroadcastb ymm6, byte ptr [rip + one]
    vmovd xmm7, r13d
    vpbroadcastb ymm7, xmm7
    vpcmpeqd ymm9, ymm9, ymm9
    lea rdi, [r9 - 32]
    .p2align 4
.Lvector:
    vmovdqa ymm0, ymmword ptr [r8]
    vpshufb ymm1, ymm3, ymm0
    vpcmpeqb ymm2, ymm0, ymm5
    vpandn ymm1, ymm2, ymm1
    vpshufb ymm2, ymm4, ymm1
    vpcmpeqb ymm2, ymm2, ymm0
    vpmovmskb eax, ymm2
    cmp eax, -1
    jne .Lvector_done
    vpsubb ymm8, ymm1, ymm6
    vpminub ymm9, ymm9, ymm8
    vperm2i128 ymm2, ymm7, ymm1, 0x21
    vpalignr ymm2, ymm1, ymm2, 15
    vpcmpgtb ymm2, ymm1, ymm2
    vpmovmskb eax, ymm2
    popcnt eax, eax
    add r10d, eax
    vmovdqa ymm7, ymm1
    add r8, 32
    cmp r8, rdi
    jbe .Lvector
.Lvector_done:
    mov r11, r8
    sub r11, rsi
    mov eax, r11d
    sub eax, r10d
    mov r10d, eax

    vextracti128 xmm8, ymm9, 1
    vpminub xmm9, xmm9, xmm8
    vpsrlw xmm8, xmm9, 8
    vpminub xmm9, xmm9, xmm8
    vphminposuw xmm9, xmm9
    vpextrw eax, xmm9, 0
    cmp eax, r15d
    cmovb r15d, eax

    vextracti128 xmm7, ymm7, 1
    vpextrb r13d, xmm7, 15
    vzeroupper

.Lscalar:
    cmp r8, r9
    je .Lcommit
    movzx eax, byte ptr [r8]
    inc r8
    lea ecx, [rax - 'a']
    cmp ecx, 'z' - 'a'
    ja .Lseparator
    movzx edx, byte ptr [rbx + rcx]
    cmp edx, 255
    je .Linvalid
    cmp r13d, edx
    sbb r10d, -1
    mov r13d, edx
    inc r11d
    lea ecx, [rdx - 1]
    cmp cl, r15b
    cmovb r15d, ecx
    jmp .Lscalar

.Lseparator:
    cmp eax, 32
    je .Lscalar
    sub eax, 9
    cmp eax, 4
    jbe .Lscalar
    jmp .Linvalid

.Lcommit:
    add r12, r10
    jc .Loverflow
    add rbp, r11
    jc .Loverflow
    jmp .Lread

.Lfinish:
    mov rax, rbp
    cmp r15d, 255
    sbb rax, 0
    lea r8d, [r15 + 1]
    movzx r8d, r8b
    lea rsi, [rip + output_buffer + 42]
    call .Lformat_distance

    mov rax, r12
    mov r8d, r13d
    call .Lformat_distance

    lea rdx, [rip + output_buffer + 42]
    sub rdx, rsi
    mov edi, 1
    call .Lwrite_all
    test eax, eax
    jnz .Lio_error
    xor edi, edi
    mov eax, SYS_exit
    syscall

.Lformat_distance:
    mov ecx, 6
    mul rcx
    test rdx, rdx
    jnz .Loverflow
    add rax, r8
    jc .Loverflow

    dec rsi
    mov byte ptr [rsi], 10
    movabs r9, 0xcccccccccccccccd
.Ldigit:
    mov ecx, eax
    mul r9
    shr rdx, 3
    lea eax, [rdx + rdx]
    lea eax, [rax + rax*4]
    sub ecx, eax
    or cl, '0'
    dec rsi
    mov [rsi], cl
    mov rax, rdx
    test rax, rax
    jnz .Ldigit
    ret

.Lwrite_all:
    mov eax, SYS_write
    syscall
    cmp rax, -EINTR
    je .Lwrite_all
    test rax, rax
    jle .Lwrite_failed
    add rsi, rax
    sub rdx, rax
    jnz .Lwrite_all
    xor eax, eax
    ret
.Lwrite_failed:
    mov eax, 1
    ret

.Linvalid:
    lea rsi, [rip + invalid_msg]
    mov edx, OFFSET invalid_len
    jmp .Lerror
.Loverflow:
    lea rsi, [rip + overflow_msg]
    mov edx, OFFSET overflow_len
    jmp .Lerror
.Lio_error:
    lea rsi, [rip + io_msg]
    mov edx, OFFSET io_len
.Lerror:
    mov edi, 2
    call .Lwrite_all
    mov edi, 1
    mov eax, SYS_exit
    syscall
.size _start, . - _start

.section .note.GNU-stack,"",@progbits
