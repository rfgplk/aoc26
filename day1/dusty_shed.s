# Day 1: Dusty Shed, x86-64 Linux, GNU as Intel syntax.
# Build: clang -nostdlib -no-pie dusty_shed.s -o dusty_shed
# Run:   ./dusty_shed < input.txt

.intel_syntax noprefix
.equ SYS_read,        0
.equ SYS_write,       1
.equ SYS_mmap,        9
.equ SYS_mremap,     25
.equ SYS_exit,       60
.equ EINTR,           4
.equ BUFFER_SIZE, 65536
.equ INITIAL_BYTES, 4096
.equ DENSE_SIZE,    1024

.section .rodata
.balign 8
max_div10:       .quad 1844674407370955161  # floor(UINT64_MAX / 10)
vector_base:     .byte '0', '0', '0', 10
vector_range:    .byte   9,   9,   9,  0
vector_pairs:    .byte  10,   1,   1,  0
vector_weights:  .word  10,   1
invalid_msg: .ascii "error: expected unsigned 64-bit decimal IDs\n"
.equ invalid_len, . - invalid_msg
few_msg:     .ascii "error: need at least three distinct IDs\n"
.equ few_len, . - few_msg
memory_msg:  .ascii "error: cannot allocate input array\n"
.equ memory_len, . - memory_msg
io_msg:      .ascii "error: input/output failure\n"
.equ io_len, . - io_msg

.section .bss
.balign 64
input_buffer: .skip BUFFER_SIZE
histogram:    .skip 8 * DENSE_SIZE
most:         .skip 48
least:        .skip 48
output_buffer:.skip 128
avx2_enabled: .skip 1

.section .text
.global _start
.type _start, @function
_start:
    # Check CPU and OS support before executing any AVX instruction
    xor eax, eax
    cpuid
    cmp eax, 7
    jb .Linit
    mov eax, 1
    cpuid
    and ecx, (1 << 27) | (1 << 28)      # OSXSAVE and AVX
    cmp ecx, (1 << 27) | (1 << 28)
    jne .Linit
    xor ecx, ecx
    xgetbv
    and eax, 6                         # XMM and YMM state enabled
    cmp eax, 6
    jne .Linit
    mov eax, 7
    xor ecx, ecx
    cpuid
    bt ebx, 5                          # AVX2
    setc byte ptr [rip + avx2_enabled]

.Linit:
    # rbx = dense counts; r12 = large-ID array; r13 = array length;
    # r14 = array capacity in bytes; r15/ebp = pending ID/flag
    lea rbx, [rip + histogram]
    xor r12d, r12d
    xor r13d, r13d
    xor r14d, r14d
    xor r15d, r15d
    xor ebp, ebp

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
    jz .Leof
    mov r8, rsi
    lea r9, [r8 + rax]
    test ebp, ebp
    jnz .Lcharacter
    cmp eax, 32
    jb .Lcharacter
    cmp byte ptr [rip + avx2_enabled], 0
    je .Lcharacter

    vpbroadcastd ymm2, dword ptr [rip + vector_base]
    vpbroadcastd ymm3, dword ptr [rip + vector_range]
    vpbroadcastd ymm4, dword ptr [rip + vector_pairs]
    vpbroadcastd ymm5, dword ptr [rip + vector_weights]
    lea rdi, [r9 - 32]
    .p2align 4
.Lvector:
    vmovdqu ymm0, ymmword ptr [r8]
    vpsubb ymm0, ymm0, ymm2
    vpmaxub ymm1, ymm0, ymm3
    vpcmpeqb ymm1, ymm1, ymm3
    vpmovmskb eax, ymm1
    cmp eax, -1
    jne .Lvector_done

    vpmaddubsw ymm0, ymm0, ymm4
    vpmaddwd ymm0, ymm0, ymm5
    vextracti128 xmm1, ymm0, 1
    vmovd eax, xmm0
    vpextrd ecx, xmm0, 1
    vpextrd edx, xmm0, 2
    vpextrd esi, xmm0, 3
    inc qword ptr [rbx + rax*8]
    inc qword ptr [rbx + rcx*8]
    inc qword ptr [rbx + rdx*8]
    inc qword ptr [rbx + rsi*8]
    vmovd eax, xmm1
    vpextrd ecx, xmm1, 1
    vpextrd edx, xmm1, 2
    vpextrd esi, xmm1, 3
    inc qword ptr [rbx + rax*8]
    inc qword ptr [rbx + rcx*8]
    inc qword ptr [rbx + rdx*8]
    inc qword ptr [rbx + rsi*8]
    add r8, 32
    cmp r8, rdi
    jbe .Lvector
.Lvector_done:
    vzeroupper

.Lcharacter:
    cmp r8, r9
    jae .Lread
    movzx eax, byte ptr [r8]
    inc r8
    lea ecx, [rax - '0']
    cmp ecx, 9
    ja .Lseparator
    cmp r15, [rip + max_div10]
    ja .Linvalid
    jb .Ldigit
    cmp ecx, 5                         # UINT64_MAX % 10.
    ja .Linvalid
.Ldigit:
    imul r15, r15, 10
    add r15, rcx
    mov ebp, 1
    jmp .Lcharacter
.Lseparator:
    cmp eax, 32                        # Space, or ASCII HT through CR
    je .Lwhitespace
    sub eax, 9
    cmp eax, 4
    ja .Linvalid
.Lwhitespace:
    test ebp, ebp
    jz .Lcharacter
    call .Lappend_id
    xor r15d, r15d
    xor ebp, ebp
    jmp .Lcharacter

.Leof:
    test ebp, ebp
    jz .Lrank_dense
    call .Lappend_id

.Lrank_dense:
    lea r14, [rip + most]
    lea r15, [rip + least]
    xor esi, esi
.Ldense_id:
    mov rdx, [rbx + rsi*8]
    test rdx, rdx
    jz .Lnext_dense_id
    mov rax, rsi
    call .Lrank_id
.Lnext_dense_id:
    inc esi
    cmp esi, DENSE_SIZE
    jb .Ldense_id

    # only IDs outside the dense histogram need sorting
    cmp r13, 2
    jb .Lrank_sparse
    mov rbp, r13
    shr rbp, 1
.Lbuild_heap:
    dec rbp
    mov rdi, rbp
    mov rsi, r13
    call .Lsift_down
    test rbp, rbp
    jnz .Lbuild_heap
    mov rbp, r13
.Lextract:
    dec rbp
    jz .Lrank_sparse
    mov rax, [r12]
    mov rdx, [r12 + rbp*8]
    mov [r12], rdx
    mov [r12 + rbp*8], rax
    xor edi, edi
    mov rsi, rbp
    call .Lsift_down
    jmp .Lextract

.Lrank_sparse:
    xor esi, esi
.Lnext_run:
    cmp rsi, r13
    jae .Lproduct
    mov rax, [r12 + rsi*8]
    mov edx, 1
    inc rsi
.Lcount_run:
    cmp rsi, r13
    jae .Lrank_run
    cmp rax, [r12 + rsi*8]
    jne .Lrank_run
    inc rdx
    inc rsi
    jmp .Lcount_run
.Lrank_run:
    call .Lrank_id
    jmp .Lnext_run

.Lproduct:
    cmp qword ptr [r14 + 32], 0         # empty third slot means <3 (heh) distinct IDs
    je .Ltoo_few
    lea rsi, [rip + output_buffer + 128]
    mov rdi, r15
    call .Lformat_product
    mov rdi, r14
    call .Lformat_product
    lea rdx, [rip + output_buffer + 128]
    sub rdx, rsi
    mov edi, 1
    call .Lwrite_all
    test eax, eax
    jnz .Lio_error
    xor edi, edi
    mov eax, SYS_exit
    syscall

.Lrank_id:
    mov rdi, r14
    mov rcx, rdx
    cmp rcx, [rdi + 32]
    jbe .Lrank_least
    call .Lrank_insert
.Lrank_least:
    mov rdi, r15
    mov rcx, rdx
    neg rcx
    cmp rcx, [rdi + 32]
    jbe .Lrank_done
.Lrank_insert:
    cmp rcx, [rdi + 16]
    jbe .Lrank_third
    movdqu xmm0, [rdi + 16]
    movdqu [rdi + 32], xmm0
    cmp rcx, [rdi]
    jbe .Lrank_second
    movdqu xmm0, [rdi]
    movdqu [rdi + 16], xmm0
    mov [rdi], rcx
    mov [rdi + 8], rax
    ret
.Lrank_second:
    mov [rdi + 16], rcx
    mov [rdi + 24], rax
    ret
.Lrank_third:
    mov [rdi + 32], rcx
    mov [rdi + 40], rax
.Lrank_done:
    ret

.Lformat_product:
    mov rax, [rdi + 8]
    mul qword ptr [rdi + 24]
    mov r9, rdx
    mul qword ptr [rdi + 40]
    mov r8, rax
    mov r10, rdx
    mov rax, r9
    mul qword ptr [rdi + 40]
    add rax, r10
    adc rdx, 0
    mov r9, rax
    mov r10, rdx

    dec rsi
    mov byte ptr [rsi], 10
    mov ebx, 10
.Ldecimal:
    xor edx, edx
    mov rax, r10
    test rax, rax
    jz .Ldecimal_middle
    div rbx
    mov r10, rax
.Ldecimal_middle:
    mov rax, r9
    or rax, rdx
    jz .Ldecimal_low
    mov rax, r9
    div rbx
    mov r9, rax
.Ldecimal_low:
    mov rax, r8
    div rbx
    mov r8, rax
    add dl, '0'
    dec rsi
    mov [rsi], dl
    or rax, r9
    or rax, r10
    jnz .Ldecimal
    ret

.Lappend_id:
    cmp r15, DENSE_SIZE
    jae .Lappend_sparse
    inc qword ptr [rbx + r15*8]
    ret
.Lappend_sparse:
    lea rax, [r13*8]
    cmp rax, r14
    jb .Lappend_store
    test r14, r14
    jz .Lallocate_sparse
    mov rdx, r14
    add rdx, rdx
    js .Lmemory_error
    mov eax, SYS_mremap
    mov rdi, r12
    mov rsi, r14
    mov r10d, 1
    syscall
    jmp .Lsave_mapping
.Lallocate_sparse:
    push r8
    push r9
    mov eax, SYS_mmap
    xor edi, edi
    mov esi, INITIAL_BYTES
    mov edx, 3
    mov r10d, 0x22
    mov r8, -1
    xor r9d, r9d
    syscall
    pop r9
    pop r8
    mov edx, INITIAL_BYTES
.Lsave_mapping:
    cmp rax, -4095
    jae .Lmemory_error
    mov r12, rax
    mov r14, rdx
.Lappend_store:
    mov [r12 + r13*8], r15
    inc r13
    ret

.Lsift_down:
    mov rax, [r12 + rdi*8]
.Lsift_loop:
    lea rcx, [rdi*2 + 1]
    cmp rcx, rsi
    jae .Lsift_store
    mov r8, [r12 + rcx*8]
    lea rdx, [rcx + 1]
    cmp rdx, rsi
    jae .Lchild_chosen
    mov r10, [r12 + rdx*8]
    cmp r8, r10
    cmovb rcx, rdx
    cmovb r8, r10
.Lchild_chosen:
    cmp rax, r8
    jae .Lsift_store
    mov [r12 + rdi*8], r8
    mov rdi, rcx
    jmp .Lsift_loop
.Lsift_store:
    mov [r12 + rdi*8], rax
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
.Ltoo_few:
    lea rsi, [rip + few_msg]
    mov edx, OFFSET few_len
    jmp .Lerror
.Lmemory_error:
    lea rsi, [rip + memory_msg]
    mov edx, OFFSET memory_len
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
