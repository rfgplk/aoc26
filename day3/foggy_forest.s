# Day 3: Foggy Forest, x86-64 Linux, GNU as Intel syntax.
# Build: clang -nostdlib -no-pie foggy_forest.s -o foggy_forest
# Run:   ./foggy_forest < input.txt

.intel_syntax noprefix
.equ SYS_read,    0
.equ SYS_write,   1
.equ SYS_mmap,    9
.equ SYS_mremap, 25
.equ SYS_exit,   60
.equ EINTR,       4
.equ INITIAL_BYTES, 65536

.section .rodata
.balign 16
tree_bytes:   .fill 16, 1, '#'
ground_bytes: .fill 16, 1, '.'
bit_pairs:    .quad 0x5555555555555555
bit_quads:    .quad 0x3333333333333333
bit_bytes:    .quad 0x0f0f0f0f0f0f0f0f
byte_sum:     .quad 0x0101010101010101

invalid_msg: .ascii "error: expected a rectangular grid of # and .\n"
.equ invalid_len, . - invalid_msg
memory_msg: .ascii "error: cannot allocate grid\n"
.equ memory_len, . - memory_msg
overflow_msg: .ascii "error: square count exceeds 64 bits\n"
.equ overflow_len, . - overflow_msg
io_msg: .ascii "error: input/output failure\n"
.equ io_len, . - io_msg

.section .bss
.balign 8
aligned_count: .skip 8
output_buffer: .skip 42

.section .text
.macro add_popcount hardware
.if \hardware
    popcnt rax, rax
.else
    mov rdx, rax
    shr rdx, 1
    and rdx, [rip + bit_pairs]
    sub rax, rdx
    mov rdx, rax
    and rax, [rip + bit_quads]
    shr rdx, 2
    and rdx, [rip + bit_quads]
    add rax, rdx
    mov rdx, rax
    shr rdx, 4
    add rax, rdx
    and rax, [rip + bit_bytes]
    imul rax, [rip + byte_sum]
    shr rax, 56
.endif
    add r14, rax
    jc .Loverflow
.endm

.macro count_aligned hardware
    xor r14d, r14d                      # Total squares.
    mov r12d, 1                         # Side length.
    mov rdi, r15
    imul rdi, rbp
    add rdi, r13                        # End of packed rows.
.Lside\@:
    cmp r12, rbx
    jae .Laligned_done\@
    cmp r12, r15
    jae .Laligned_done\@
    mov r10, r12
    shr r10, 6
    shl r10, 3                          # Whole-word offset in bytes.
    mov r11, rbx
    sub r11, r12
    dec r11
    shr r11, 6
    shl r11, 3                          # Last word with possible left corners.
    mov r8, r13
    mov r9, r12
    imul r9, rbp
    add r9, r13

    .p2align 4
.Lpair\@:
    xor esi, esi
.Lword\@:
    # Intersect the two rows at both endpoints. Each common bit in the
    # shifted and unshifted intersections represents one square.
    lea rcx, [rsi + r10]
    mov rax, [r8 + rcx]
    and rax, [r9 + rcx]
    mov rdx, [r8 + rcx + 8]
    and rdx, [r9 + rcx + 8]
    mov ecx, r12d
    shrd rax, rdx, cl
    and rax, [r8 + rsi]
    and rax, [r9 + rsi]
    add_popcount \hardware
    add rsi, 8
    cmp rsi, r11
    jbe .Lword\@
    add r8, rbp
    add r9, rbp
    cmp r9, rdi
    jb .Lpair\@
    inc r12
    jmp .Lside\@
.Laligned_done\@:
    mov [rip + aligned_count], r14
.endm

.equ ROTATED_WIDTH, 0
.equ ROTATED_SPAN,  8
.equ ROTATED_A,    16
.equ ROTATED_B,    24
.equ ROTATED_STACK, 32

.macro shifted_word row, shift
    mov rax, [\row + rsi]
    mov rdx, [\row + rsi + 8]
    mov ecx, dword ptr [rsp + \shift]
    shrd rax, rdx, cl
.endm

.macro count_rotated hardware
    sub rsp, ROTATED_STACK
    mov [rsp + ROTATED_WIDTH], rbx
    mov qword ptr [rsp + ROTATED_SPAN], 2
.Lspan\@:
    mov rax, [rsp + ROTATED_SPAN]
    mov rdi, [rsp + ROTATED_WIDTH]
    cmp rax, rdi
    jae .Lrotated_done\@
    cmp rax, r15
    jae .Lrotated_done\@
    sub rdi, rax
    dec rdi
    shr rdi, 6
    shl rdi, 3                          # Last candidate word offset in bytes.
    mov qword ptr [rsp + ROTATED_A], 1

.Lorientation\@:
    # For span = a + b, the top, left, right, and bottom corners are
    # (a, 0), (0, b), (span, a), and (b, span) within the bounding box.
    mov rax, [rsp + ROTATED_SPAN]
    mov rcx, [rsp + ROTATED_A]
    mov rdx, rax
    sub rdx, rcx
    mov [rsp + ROTATED_B], rdx

    # Include the horizontal whole-word offsets in the initial row pointers.
    mov r8, rcx
    shr r8, 6
    lea r8, [r13 + r8*8]                # Top.
    mov r9, rdx
    imul r9, rbp
    add r9, r13                         # Left.
    mov r10, rcx
    imul r10, rbp
    mov r12, rax
    shr r12, 6
    lea r10, [r10 + r12*8]
    add r10, r13                        # Right.
    mov r11, rax
    imul r11, rbp
    shr rdx, 6
    lea r11, [r11 + rdx*8]
    add r11, r13                        # Bottom.
    mov rbx, r15
    sub rbx, rcx
    imul rbx, rbp
    add rbx, r13                        # End of left row placements.

    .p2align 4
.Lplacement\@:
    xor esi, esi
.Lrotated_word\@:
    shifted_word r10, ROTATED_SPAN
    and rax, [r9 + rsi]
    jz .Lrotated_next_word\@
    mov r12, rax
    shifted_word r8, ROTATED_A
    and r12, rax
    shifted_word r11, ROTATED_B
    and rax, r12
    add_popcount \hardware

.Lrotated_next_word\@:
    add rsi, 8
    cmp rsi, rdi
    jbe .Lrotated_word\@
    add r8, rbp
    add r9, rbp
    add r10, rbp
    add r11, rbp
    cmp r9, rbx
    jb .Lplacement\@
    mov rcx, [rsp + ROTATED_A]
    inc rcx
    mov [rsp + ROTATED_A], rcx
    cmp rcx, [rsp + ROTATED_SPAN]
    jb .Lorientation\@
    inc qword ptr [rsp + ROTATED_SPAN]
    jmp .Lspan\@
.Lrotated_done\@:
    add rsp, ROTATED_STACK
.endm

.global _start
.type _start, @function
_start:
    mov r14d, INITIAL_BYTES
    mov rsi, r14
    call .Lallocate
    mov r12, rax                        # Raw input base.
    xor r13d, r13d                      # Bytes read.

.Lread:
    mov eax, SYS_read
    xor edi, edi
    lea rsi, [r12 + r13]
    mov rdx, r14
    sub rdx, r13
    syscall
    cmp rax, -EINTR
    je .Lread
    test rax, rax
    js .Lio_error
    jz .Llayout
    add r13, rax
    cmp r13, r14
    jb .Lread

    mov eax, SYS_mremap
    mov rdi, r12
    mov rsi, r14
    mov rdx, r14
    add rdx, rdx
    js .Lmemory_error
    mov r10d, 1                         # MREMAP_MAYMOVE.
    syscall
    test rax, rax
    js .Lmemory_error
    mov r12, rax
    mov r14, rdx
    jmp .Lread

.Llayout:
    test r13, r13
    jz .Lzero
    # The first line establishes the width and the byte stride.
    mov rdi, r12
    mov rcx, r13
    mov al, 10
    repne scasb
    mov rbx, rdi
    sub rbx, r12
    lea r14, [rbx + 1]
    cmp byte ptr [rdi - 1], 10
    jne .Lwidth
    mov r14, rbx
    dec rbx
    jz .Linvalid
    cmp byte ptr [rdi - 2], 13
    jne .Lwidth
    dec rbx
    jz .Linvalid

.Lwidth:
    mov rax, r13
    xor edx, edx
    div r14
    mov r15, rax                       # Height, including an unterminated row.
    test rdx, rdx
    jz .Lallocate_rows
    cmp rdx, rbx
    jne .Linvalid
    inc r15

.Lallocate_rows:
    lea rbp, [rbx - 1]
    shr rbp, 6
    lea rbp, [rbp*8 + 16]              # Packed row stride with one zero guard word.
    mov rax, rbp
    mul r15
    test rdx, rdx
    jnz .Lmemory_error
    mov rsi, rax
    call .Lallocate
    lea r10, [r12 + r13]               # End of raw input.
    mov r8, r12
    mov r9, rax
    mov r13, rax                       # Packed rows.
    movdqa xmm2, [rip + tree_bytes]
    movdqa xmm3, [rip + ground_bytes]

.Lpack_row:
    mov rsi, r8
    mov rdi, r9
    mov r11, rbx
    cmp r11, 16
    jb .Lpack_tail
    .p2align 4
.Lpack_vector:
    movdqu xmm0, [rsi]
    movdqa xmm1, xmm0
    pcmpeqb xmm0, xmm2
    pcmpeqb xmm1, xmm3
    por xmm1, xmm0
    pmovmskb eax, xmm1
    cmp eax, 65535
    jne .Linvalid
    pmovmskb eax, xmm0
    mov [rdi], ax
    add rsi, 16
    add rdi, 2
    sub r11, 16
    cmp r11, 16
    jae .Lpack_vector

.Lpack_tail:
    test r11, r11
    jz .Lseparator
    xor eax, eax
    xor ecx, ecx
.Lpack_cell:
    movzx edx, byte ptr [rsi]
    inc rsi
    cmp edx, '#'
    jne .Lground
    bts eax, ecx
    jmp .Lnext_cell
.Lground:
    cmp edx, '.'
    jne .Linvalid
.Lnext_cell:
    inc ecx
    cmp rcx, r11
    jb .Lpack_cell
    mov [rdi], ax

.Lseparator:
    cmp rsi, r10
    je .Ldispatch
    lea rcx, [rbx + 1]
    cmp rcx, r14
    je .Lcheck_lf
    cmp word ptr [rsi], 0x0a0d
    jne .Linvalid
    jmp .Lnext_row
.Lcheck_lf:
    cmp byte ptr [rsi], 10
    jne .Linvalid
.Lnext_row:
    add r8, r14
    add r9, rbp
    cmp r8, r10
    jb .Lpack_row

.Ldispatch:
    mov rsi, rbx
    mov eax, 1
    cpuid
    mov rbx, rsi
    bt ecx, 23                         # POPCNT.
    jnc .Lsoftware
    count_aligned 1
    count_rotated 1
    jmp .Lfinish
.Lsoftware:
    count_aligned 0
    count_rotated 0
    jmp .Lfinish

.Lzero:
    xor r14d, r14d
.Lfinish:
    lea rsi, [rip + output_buffer + 42]
    mov rax, r14
    call .Lformat_count
    mov rax, [rip + aligned_count]
    call .Lformat_count

    lea rdx, [rip + output_buffer + 42]
    sub rdx, rsi
    mov edi, 1
    call .Lwrite_all
    test eax, eax
    jnz .Lio_error
    xor edi, edi
    mov eax, SYS_exit
    syscall

.Lformat_count:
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

.Lallocate:
    mov eax, SYS_mmap
    xor edi, edi
    mov edx, 3                         # PROT_READ | PROT_WRITE.
    mov r10d, 0x22                     # MAP_PRIVATE | MAP_ANONYMOUS.
    mov r8d, -1
    xor r9d, r9d
    syscall
    test rax, rax
    js .Lmemory_error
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
.Lmemory_error:
    lea rsi, [rip + memory_msg]
    mov edx, OFFSET memory_len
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
