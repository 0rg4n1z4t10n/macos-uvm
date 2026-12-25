	.build_version macos, 13, 0
	.section	__TEXT,__text,regular,pure_instructions
                                        ## Start of file scope inline assembly
	.globl	_begin
_begin:
	xorl	%ebp, %ebp
	andq	$-16, %rsp
	callq	_start

                                        ## End of file scope inline assembly
	.file	1 "/home/user/macos-uvm" "vmm/guest/pid1.c"
	.file	2 "/root/.cache/macos-uvm-check/zig-0.15.2/ziglang/lib/libc/include/any-macos-any/sys/_types" "_uintptr_t.h"
	.file	3 "/root/.cache/macos-uvm-check/zig-0.15.2/ziglang/lib/include" "__stddef_size_t.h"
	.globl	_memset                         ## -- Begin function memset
	.p2align	4
_memset:                                ## @memset
Lfunc_begin0:
	.loc	1 219 0                         ## vmm/guest/pid1.c:219:0
	.cfi_startproc
## %bb.0:
	pushq	%rbp
	.cfi_def_cfa_offset 16
	.cfi_offset %rbp, -16
	movq	%rsp, %rbp
	.cfi_def_cfa_register %rbp
	subq	$64, %rsp
	movq	%rdi, -8(%rbp)
	movl	%esi, -12(%rbp)
	movq	%rdx, -24(%rbp)
Ltmp0:
	.loc	1 220 26 prologue_end           ## vmm/guest/pid1.c:220:26
	movq	-8(%rbp), %rax
	.loc	1 220 22 is_stmt 0              ## vmm/guest/pid1.c:220:22
	movq	%rax, -32(%rbp)
LBB0_1:                                 ## =>This Inner Loop Header: Depth=1
Ltmp1:
	.loc	1 220 30                        ## vmm/guest/pid1.c:220:30
	movq	-24(%rbp), %rax
	movq	%rax, %rcx
	addq	$-1, %rcx
	movq	%rcx, -24(%rbp)
Ltmp2:
	.loc	1 220 2                         ## vmm/guest/pid1.c:220:2
	cmpq	$0, %rax
	je	LBB0_6
## %bb.2:                               ##   in Loop: Header=BB0_1 Depth=1
Ltmp3:
	.loc	1 221 14 is_stmt 1              ## vmm/guest/pid1.c:221:14
	movl	-12(%rbp), %eax
	.loc	1 221 8 is_stmt 0               ## vmm/guest/pid1.c:221:8
	movb	%al, %cl
	.loc	1 221 4                         ## vmm/guest/pid1.c:221:4
	movq	-32(%rbp), %rax
	.loc	1 221 6                         ## vmm/guest/pid1.c:221:6
	movb	%cl, (%rax)
## %bb.3:                               ##   in Loop: Header=BB0_1 Depth=1
	.loc	1 220 35 is_stmt 1              ## vmm/guest/pid1.c:220:35
	movq	-32(%rbp), %rdx
	movq	%rdx, -56(%rbp)                 ## 8-byte Spill
	testq	%rdx, %rdx
	setne	%al
	movq	%rdx, %rcx
	incq	%rcx
	movq	%rcx, -48(%rbp)                 ## 8-byte Spill
	movq	%rcx, -40(%rbp)                 ## 8-byte Spill
	setne	%sil
	xorb	%sil, %al
	xorb	$1, %al
	cmpq	%rdx, %rcx
	setae	%cl
	andb	$-1, %cl
	andb	%cl, %al
	testb	$1, %al
	jne	LBB0_5
## %bb.4:                               ##   in Loop: Header=BB0_1 Depth=1
	.loc	1 0 35 is_stmt 0                ## vmm/guest/pid1.c:0:35
	movq	-40(%rbp), %rdx                 ## 8-byte Reload
	movq	-56(%rbp), %rsi                 ## 8-byte Reload
	.loc	1 220 35                        ## vmm/guest/pid1.c:220:35
	leaq	l___unnamed_1(%rip), %rdi
	callq	___ubsan_handle_pointer_overflow
LBB0_5:                                 ##   in Loop: Header=BB0_1 Depth=1
	.loc	1 0 35                          ## vmm/guest/pid1.c:0:35
	movq	-48(%rbp), %rax                 ## 8-byte Reload
	.loc	1 220 35                        ## vmm/guest/pid1.c:220:35
	movq	%rax, -32(%rbp)
	.loc	1 220 2                         ## vmm/guest/pid1.c:220:2
	jmp	LBB0_1
Ltmp4:
LBB0_6:
	.loc	1 222 9 is_stmt 1               ## vmm/guest/pid1.c:222:9
	movq	-8(%rbp), %rax
	.loc	1 222 2 epilogue_begin is_stmt 0 ## vmm/guest/pid1.c:222:2
	addq	$64, %rsp
	popq	%rbp
	retq
Ltmp5:
Lfunc_end0:
	.cfi_endproc
                                        ## -- End function
	.globl	_start                          ## -- Begin function start
	.p2align	4
_start:                                 ## @start
Lfunc_begin1:
	.loc	1 226 0 is_stmt 1               ## vmm/guest/pid1.c:226:0
	.cfi_startproc
## %bb.0:
	pushq	%rbp
	.cfi_def_cfa_offset 16
	.cfi_offset %rbp, -16
	movq	%rsp, %rbp
	.cfi_def_cfa_register %rbp
	subq	$256, %rsp                      ## imm = 0x100
Ltmp6:
	.loc	1 228 11 prologue_end           ## vmm/guest/pid1.c:228:11
	movq	$1, -8(%rbp)
	.loc	1 229 2                         ## vmm/guest/pid1.c:229:2
	leaq	-8(%rbp), %r9
	movl	$33554706, %edi                 ## imm = 0x2000112
	leaq	_start.flags_name(%rip), %rsi
	movl	$15, %edx
	xorl	%eax, %eax
	movl	%eax, %r8d
	movq	%r8, %rcx
	movq	$8, (%rsp)
	callq	_call
	.loc	1 231 2                         ## vmm/guest/pid1.c:231:2
	movl	$1, %edi
	callq	_handle_all
	.loc	1 232 2                         ## vmm/guest/pid1.c:232:2
	movl	$20, %edi
	xorl	%eax, %eax
	movl	%eax, %esi
	callq	_handle
	.loc	1 233 12                        ## vmm/guest/pid1.c:233:12
	movl	$33554794, %edi                 ## imm = 0x200016A
	xorl	%eax, %eax
	movl	%eax, %r9d
	movq	%r9, %rsi
	movq	%r9, %rdx
	movq	%r9, %rcx
	movq	%r9, %r8
	movq	$0, (%rsp)
	callq	_call
	.loc	1 233 7 is_stmt 0               ## vmm/guest/pid1.c:233:7
	movq	%rax, -16(%rbp)
	.loc	1 234 2 is_stmt 1               ## vmm/guest/pid1.c:234:2
	movq	-16(%rbp), %rsi
	movl	$33554524, %edi                 ## imm = 0x200005C
	movl	$2, %edx
	movl	$1, %ecx
	xorl	%eax, %eax
	movl	%eax, %r9d
	movq	%r9, %r8
	movq	$0, (%rsp)
	callq	_call
Ltmp7:
	.loc	1 236 16                        ## vmm/guest/pid1.c:236:16
	movl	$0, -20(%rbp)
LBB1_1:                                 ## =>This Inner Loop Header: Depth=1
Ltmp8:
	.loc	1 236 23 is_stmt 0              ## vmm/guest/pid1.c:236:23
	movl	-20(%rbp), %eax
                                        ## kill: def $rax killed $eax
	.loc	1 236 25                        ## vmm/guest/pid1.c:236:25
	cmpq	$4, %rax
Ltmp9:
	.loc	1 236 2                         ## vmm/guest/pid1.c:236:2
	jae	LBB1_10
## %bb.2:                               ##   in Loop: Header=BB1_1 Depth=1
Ltmp10:
	.loc	1 237 21 is_stmt 1              ## vmm/guest/pid1.c:237:21
	leaq	-52(%rbp), %rax
	movq	%rax, -160(%rbp)                ## 8-byte Spill
	.loc	1 237 49 is_stmt 0              ## vmm/guest/pid1.c:237:49
	movl	-20(%rbp), %eax
	movl	%eax, -148(%rbp)                ## 4-byte Spill
	.loc	1 237 42                        ## vmm/guest/pid1.c:237:42
	movl	%eax, %eax
                                        ## kill: def $rax killed $eax
	cmpq	$4, %rax
	jb	LBB1_4
## %bb.3:                               ##   in Loop: Header=BB1_1 Depth=1
	.loc	1 0 42                          ## vmm/guest/pid1.c:0:42
	movl	-148(%rbp), %eax                ## 4-byte Reload
	.loc	1 237 42                        ## vmm/guest/pid1.c:237:42
	movl	%eax, %eax
	movl	%eax, %esi
	leaq	l___unnamed_2(%rip), %rdi
	callq	___ubsan_handle_out_of_bounds
LBB1_4:                                 ##   in Loop: Header=BB1_1 Depth=1
	.loc	1 0 42                          ## vmm/guest/pid1.c:0:42
	movl	-148(%rbp), %eax                ## 4-byte Reload
	.loc	1 237 42                        ## vmm/guest/pid1.c:237:42
	movl	%eax, %eax
	movl	%eax, %edx
	leaq	_start.wanted(%rip), %rcx
	shlq	$2, %rdx
	xorl	%eax, %eax
	addq	%rdx, %rcx
	movq	%rcx, -176(%rbp)                ## 8-byte Spill
	movb	%al, %dl
	movq	%rcx, -168(%rbp)                ## 8-byte Spill
	setne	%al
	xorb	$-1, %dl
	leaq	_start.wanted(%rip), %rsi
	cmpq	%rsi, %rcx
	setae	%cl
	andb	%dl, %cl
	andb	%cl, %al
	testb	$1, %al
	jne	LBB1_6
## %bb.5:                               ##   in Loop: Header=BB1_1 Depth=1
	.loc	1 0 42                          ## vmm/guest/pid1.c:0:42
	movq	-168(%rbp), %rdx                ## 8-byte Reload
	.loc	1 237 42                        ## vmm/guest/pid1.c:237:42
	leaq	l___unnamed_3(%rip), %rdi
	leaq	_start.wanted(%rip), %rsi
	callq	___ubsan_handle_pointer_overflow
LBB1_6:                                 ##   in Loop: Header=BB1_1 Depth=1
	.loc	1 0 42                          ## vmm/guest/pid1.c:0:42
	movq	-176(%rbp), %rcx                ## 8-byte Reload
	.loc	1 237 42                        ## vmm/guest/pid1.c:237:42
	cmpq	$0, %rcx
	setne	%al
	andq	$3, %rcx
	cmpq	$0, %rcx
	sete	%cl
	andb	%cl, %al
	testb	$1, %al
	jne	LBB1_8
## %bb.7:                               ##   in Loop: Header=BB1_1 Depth=1
	.loc	1 0 42                          ## vmm/guest/pid1.c:0:42
	movq	-176(%rbp), %rsi                ## 8-byte Reload
	.loc	1 237 42                        ## vmm/guest/pid1.c:237:42
	leaq	l___unnamed_4(%rip), %rdi
	callq	___ubsan_handle_type_mismatch_v1
LBB1_8:                                 ##   in Loop: Header=BB1_1 Depth=1
	.loc	1 0 42                          ## vmm/guest/pid1.c:0:42
	movq	-160(%rbp), %rax                ## 8-byte Reload
	movq	-176(%rbp), %rcx                ## 8-byte Reload
	.loc	1 237 31                        ## vmm/guest/pid1.c:237:31
	movslq	(%rcx), %rcx
	.loc	1 237 21                        ## vmm/guest/pid1.c:237:21
	movq	%rcx, (%rax)
	movw	$-6, -44(%rbp)
	movw	$1, -42(%rbp)
	movl	$0, -40(%rbp)
	movq	$0, -36(%rbp)
	movq	$0, -28(%rbp)
	.loc	1 238 3 is_stmt 1               ## vmm/guest/pid1.c:238:3
	movq	-16(%rbp), %rsi
	leaq	-52(%rbp), %rdx
	movl	$33554795, %edi                 ## imm = 0x200016B
	movl	$1, %ecx
	xorl	%eax, %eax
	movl	%eax, %r9d
	movq	%r9, %r8
	movq	$0, (%rsp)
	callq	_call
Ltmp11:
## %bb.9:                               ##   in Loop: Header=BB1_1 Depth=1
	.loc	1 236 60                        ## vmm/guest/pid1.c:236:60
	movl	-20(%rbp), %eax
	addl	$1, %eax
	movl	%eax, -20(%rbp)
	.loc	1 236 2 is_stmt 0               ## vmm/guest/pid1.c:236:2
	jmp	LBB1_1
Ltmp12:
LBB1_10:
	.loc	1 246 14 is_stmt 1              ## vmm/guest/pid1.c:246:14
	leaq	L_.str(%rip), %rdi
	movl	$287, %esi                      ## imm = 0x11F
	callq	_choice
	.loc	1 246 6 is_stmt 0               ## vmm/guest/pid1.c:246:6
	movl	%eax, -56(%rbp)
	.loc	1 247 13 is_stmt 1              ## vmm/guest/pid1.c:247:13
	movl	-56(%rbp), %eax
	movl	%eax, -180(%rbp)                ## 4-byte Spill
	.loc	1 247 19 is_stmt 0              ## vmm/guest/pid1.c:247:19
	movb	$1, %al
	testb	$1, %al
	jne	LBB1_12
## %bb.11:
	.loc	1 0 19                          ## vmm/guest/pid1.c:0:19
	movl	-180(%rbp), %eax                ## 4-byte Reload
	.loc	1 247 19                        ## vmm/guest/pid1.c:247:19
	movl	%eax, %eax
	movl	%eax, %esi
	leaq	l___unnamed_5(%rip), %rdi
	movl	$9, %edx
	callq	___ubsan_handle_shift_out_of_bounds
LBB1_12:
	.loc	1 0 19                          ## vmm/guest/pid1.c:0:19
	movl	-180(%rbp), %ecx                ## 4-byte Reload
	.loc	1 247 19                        ## vmm/guest/pid1.c:247:19
	sarl	$9, %ecx
	.loc	1 247 24                        ## vmm/guest/pid1.c:247:24
	andl	$1, %ecx
	movl	%ecx, -192(%rbp)                ## 4-byte Spill
	.loc	1 247 10                        ## vmm/guest/pid1.c:247:10
	movl	_helpers(%rip), %eax
	movl	%eax, -188(%rbp)                ## 4-byte Spill
	subl	%ecx, %eax
	movl	%eax, -184(%rbp)                ## 4-byte Spill
	seto	%al
	xorb	$-1, %al
	testb	$1, %al
	jne	LBB1_14
## %bb.13:
	.loc	1 0 10                          ## vmm/guest/pid1.c:0:10
	movl	-192(%rbp), %eax                ## 4-byte Reload
	movl	-188(%rbp), %ecx                ## 4-byte Reload
	.loc	1 247 10                        ## vmm/guest/pid1.c:247:10
	movl	%ecx, %ecx
	movl	%ecx, %esi
	movl	%eax, %eax
	movl	%eax, %edx
	leaq	l___unnamed_6(%rip), %rdi
	callq	___ubsan_handle_sub_overflow
LBB1_14:
	.loc	1 0 10                          ## vmm/guest/pid1.c:0:10
	movl	-184(%rbp), %eax                ## 4-byte Reload
	.loc	1 247 10                        ## vmm/guest/pid1.c:247:10
	movl	%eax, _helpers(%rip)
Ltmp13:
	.loc	1 248 6 is_stmt 1               ## vmm/guest/pid1.c:248:6
	movl	-56(%rbp), %eax
	.loc	1 248 12 is_stmt 0              ## vmm/guest/pid1.c:248:12
	andl	$2, %eax
	cmpl	$0, %eax
	je	LBB1_16
## %bb.15:
	.loc	1 249 3 is_stmt 1               ## vmm/guest/pid1.c:249:3
	movl	$4294967295, %edi               ## imm = 0xFFFFFFFF
	xorl	%edx, %edx
	movl	%edx, %esi
	callq	_warm
Ltmp14:
LBB1_16:
	.loc	1 250 11                        ## vmm/guest/pid1.c:250:11
	movl	$1, -60(%rbp)
LBB1_17:                                ## =>This Loop Header: Depth=1
                                        ##     Child Loop BB1_20 Depth 2
                                        ##       Child Loop BB1_26 Depth 3
                                        ##     Child Loop BB1_46 Depth 2
                                        ##       Child Loop BB1_47 Depth 3
Ltmp15:
	.loc	1 251 7                         ## vmm/guest/pid1.c:251:7
	movl	$0, -64(%rbp)
	.loc	1 252 14                        ## vmm/guest/pid1.c:252:14
	callq	_fork_
	.loc	1 252 8 is_stmt 0               ## vmm/guest/pid1.c:252:8
	movq	%rax, -72(%rbp)
Ltmp16:
	.loc	1 253 11 is_stmt 1              ## vmm/guest/pid1.c:253:11
	cmpq	$0, -72(%rbp)
	jne	LBB1_19
## %bb.18:                              ##   in Loop: Header=BB1_17 Depth=1
Ltmp17:
	.loc	1 254 4                         ## vmm/guest/pid1.c:254:4
	leaq	L_.str.1(%rip), %rdi
	leaq	L_.str.2(%rip), %rsi
	callq	_run
	.loc	1 255 4                         ## vmm/guest/pid1.c:255:4
	movl	$33554433, %edi                 ## imm = 0x2000001
	movl	$1, %esi
	xorl	%eax, %eax
	movl	%eax, %r9d
	movq	%r9, %rdx
	movq	%r9, %rcx
	movq	%r9, %r8
	movq	$0, (%rsp)
	callq	_call
Ltmp18:
LBB1_19:                                ##   in Loop: Header=BB1_17 Depth=1
	.loc	1 257 12                        ## vmm/guest/pid1.c:257:12
	movl	$0, -84(%rbp)
LBB1_20:                                ##   Parent Loop BB1_17 Depth=1
                                        ## =>  This Loop Header: Depth=2
                                        ##       Child Loop BB1_26 Depth 3
Ltmp19:
	.loc	1 257 19 is_stmt 0              ## vmm/guest/pid1.c:257:19
	xorl	%eax, %eax
                                        ## kill: def $al killed $al killed $eax
	cmpl	$0, -60(%rbp)
	movb	%al, -193(%rbp)                 ## 1-byte Spill
	.loc	1 257 25                        ## vmm/guest/pid1.c:257:25
	je	LBB1_23
## %bb.21:                              ##   in Loop: Header=BB1_20 Depth=2
	.loc	1 257 29                        ## vmm/guest/pid1.c:257:29
	movl	-56(%rbp), %ecx
	.loc	1 257 35                        ## vmm/guest/pid1.c:257:35
	andl	$1, %ecx
	xorl	%eax, %eax
                                        ## kill: def $al killed $al killed $eax
	cmpl	$0, %ecx
	movb	%al, -193(%rbp)                 ## 1-byte Spill
	.loc	1 257 40                        ## vmm/guest/pid1.c:257:40
	je	LBB1_23
## %bb.22:                              ##   in Loop: Header=BB1_20 Depth=2
	.loc	1 257 43                        ## vmm/guest/pid1.c:257:43
	movl	-84(%rbp), %eax
	.loc	1 257 45                        ## vmm/guest/pid1.c:257:45
	cmpl	_helpers(%rip), %eax
	setl	%al
	movb	%al, -193(%rbp)                 ## 1-byte Spill
Ltmp20:
LBB1_23:                                ##   in Loop: Header=BB1_20 Depth=2
	.loc	1 0 45                          ## vmm/guest/pid1.c:0:45
	movb	-193(%rbp), %al                 ## 1-byte Reload
	.loc	1 257 3                         ## vmm/guest/pid1.c:257:3
	testb	$1, %al
	jne	LBB1_24
	jmp	LBB1_41
LBB1_24:                                ##   in Loop: Header=BB1_20 Depth=2
Ltmp21:
	.loc	1 258 8 is_stmt 1               ## vmm/guest/pid1.c:258:8
	callq	_fork_
	.loc	1 258 16 is_stmt 0              ## vmm/guest/pid1.c:258:16
	cmpq	$0, %rax
	jne	LBB1_37
## %bb.25:                              ##   in Loop: Header=BB1_20 Depth=2
Ltmp22:
	.loc	1 259 18 is_stmt 1              ## vmm/guest/pid1.c:259:18
	movl	-84(%rbp), %eax
	.loc	1 259 14 is_stmt 0              ## vmm/guest/pid1.c:259:14
	movl	%eax, -88(%rbp)
LBB1_26:                                ##   Parent Loop BB1_17 Depth=1
                                        ##     Parent Loop BB1_20 Depth=2
                                        ## =>    This Inner Loop Header: Depth=3
Ltmp23:
	.loc	1 259 21                        ## vmm/guest/pid1.c:259:21
	movl	-56(%rbp), %ecx
	.loc	1 259 27                        ## vmm/guest/pid1.c:259:27
	andl	$32, %ecx
	xorl	%eax, %eax
                                        ## kill: def $al killed $al killed $eax
	cmpl	$0, %ecx
	movb	%al, -194(%rbp)                 ## 1-byte Spill
	.loc	1 259 32                        ## vmm/guest/pid1.c:259:32
	je	LBB1_28
## %bb.27:                              ##   in Loop: Header=BB1_26 Depth=3
	.loc	1 259 46                        ## vmm/guest/pid1.c:259:46
	movl	-88(%rbp), %edi
	.loc	1 259 40                        ## vmm/guest/pid1.c:259:40
	callq	_cache
	movq	%rax, %rdi
	.loc	1 259 35                        ## vmm/guest/pid1.c:259:35
	callq	_sign
	movb	%al, -194(%rbp)                 ## 1-byte Spill
Ltmp24:
LBB1_28:                                ##   in Loop: Header=BB1_26 Depth=3
	.loc	1 0 35                          ## vmm/guest/pid1.c:0:35
	movb	-194(%rbp), %al                 ## 1-byte Reload
	.loc	1 259 5                         ## vmm/guest/pid1.c:259:5
	testb	$1, %al
	jne	LBB1_29
	jmp	LBB1_33
LBB1_29:                                ##   in Loop: Header=BB1_26 Depth=3
	jmp	LBB1_30
LBB1_30:                                ##   in Loop: Header=BB1_26 Depth=3
Ltmp25:
	.loc	1 259 56                        ## vmm/guest/pid1.c:259:56
	movl	_helpers(%rip), %ecx
	movl	%ecx, -208(%rbp)                ## 4-byte Spill
	.loc	1 259 53                        ## vmm/guest/pid1.c:259:53
	movl	-88(%rbp), %eax
	movl	%eax, -204(%rbp)                ## 4-byte Spill
	addl	%ecx, %eax
	movl	%eax, -200(%rbp)                ## 4-byte Spill
	seto	%al
	xorb	$-1, %al
	testb	$1, %al
	jne	LBB1_32
## %bb.31:                              ##   in Loop: Header=BB1_26 Depth=3
	.loc	1 0 53                          ## vmm/guest/pid1.c:0:53
	movl	-208(%rbp), %eax                ## 4-byte Reload
	movl	-204(%rbp), %ecx                ## 4-byte Reload
	.loc	1 259 53                        ## vmm/guest/pid1.c:259:53
	movl	%ecx, %ecx
	movl	%ecx, %esi
	movl	%eax, %eax
	movl	%eax, %edx
	leaq	l___unnamed_7(%rip), %rdi
	callq	___ubsan_handle_add_overflow
LBB1_32:                                ##   in Loop: Header=BB1_26 Depth=3
	.loc	1 0 53                          ## vmm/guest/pid1.c:0:53
	movl	-200(%rbp), %eax                ## 4-byte Reload
	.loc	1 259 53                        ## vmm/guest/pid1.c:259:53
	movl	%eax, -88(%rbp)
	.loc	1 259 5                         ## vmm/guest/pid1.c:259:5
	jmp	LBB1_26
Ltmp26:
LBB1_33:                                ##   in Loop: Header=BB1_20 Depth=2
	.loc	1 261 10 is_stmt 1              ## vmm/guest/pid1.c:261:10
	movl	-84(%rbp), %eax
	movl	%eax, -216(%rbp)                ## 4-byte Spill
	.loc	1 261 13 is_stmt 0              ## vmm/guest/pid1.c:261:13
	movl	-56(%rbp), %eax
	.loc	1 261 19                        ## vmm/guest/pid1.c:261:19
	andl	$4, %eax
	movl	%eax, -212(%rbp)                ## 4-byte Spill
	.loc	1 261 26                        ## vmm/guest/pid1.c:261:26
	movl	-56(%rbp), %eax
	.loc	1 261 32                        ## vmm/guest/pid1.c:261:32
	andl	$8, %eax
	cmpl	$0, %eax
	.loc	1 261 24                        ## vmm/guest/pid1.c:261:24
	jne	LBB1_35
## %bb.34:                              ##   in Loop: Header=BB1_20 Depth=2
	xorl	%eax, %eax
	movl	%eax, -220(%rbp)                ## 4-byte Spill
	jmp	LBB1_36
LBB1_35:                                ##   in Loop: Header=BB1_20 Depth=2
	.loc	1 261 43                        ## vmm/guest/pid1.c:261:43
	movl	-56(%rbp), %edx
	.loc	1 261 49                        ## vmm/guest/pid1.c:261:49
	andl	$16, %edx
	.loc	1 261 43                        ## vmm/guest/pid1.c:261:43
	movl	$1, %eax
	movl	$2, %ecx
	cmpl	$0, %edx
	cmovnel	%ecx, %eax
	movl	%eax, -220(%rbp)                ## 4-byte Spill
LBB1_36:                                ##   in Loop: Header=BB1_20 Depth=2
	.loc	1 0 43                          ## vmm/guest/pid1.c:0:43
	movl	-212(%rbp), %esi                ## 4-byte Reload
	movl	-216(%rbp), %edi                ## 4-byte Reload
	movl	-220(%rbp), %edx                ## 4-byte Reload
	.loc	1 261 5                         ## vmm/guest/pid1.c:261:5
	callq	_warm
	.loc	1 262 5 is_stmt 1               ## vmm/guest/pid1.c:262:5
	movl	$33554433, %edi                 ## imm = 0x2000001
	xorl	%eax, %eax
	movl	%eax, %r9d
	movq	%r9, %rsi
	movq	%r9, %rdx
	movq	%r9, %rcx
	movq	%r9, %r8
	movq	$0, (%rsp)
	callq	_call
Ltmp27:
LBB1_37:                                ##   in Loop: Header=BB1_20 Depth=2
	.loc	1 258 19                        ## vmm/guest/pid1.c:258:19
	jmp	LBB1_38
Ltmp28:
LBB1_38:                                ##   in Loop: Header=BB1_20 Depth=2
	.loc	1 257 57                        ## vmm/guest/pid1.c:257:57
	movl	-84(%rbp), %eax
	movl	%eax, -228(%rbp)                ## 4-byte Spill
	incl	%eax
	movl	%eax, -224(%rbp)                ## 4-byte Spill
	seto	%al
	xorb	$-1, %al
	testb	$1, %al
	jne	LBB1_40
## %bb.39:                              ##   in Loop: Header=BB1_20 Depth=2
	.loc	1 0 57 is_stmt 0                ## vmm/guest/pid1.c:0:57
	movl	-228(%rbp), %eax                ## 4-byte Reload
	.loc	1 257 57                        ## vmm/guest/pid1.c:257:57
	movl	%eax, %eax
	movl	%eax, %esi
	leaq	l___unnamed_8(%rip), %rdi
	movl	$1, %edx
	callq	___ubsan_handle_add_overflow
LBB1_40:                                ##   in Loop: Header=BB1_20 Depth=2
	.loc	1 0 57                          ## vmm/guest/pid1.c:0:57
	movl	-224(%rbp), %eax                ## 4-byte Reload
	.loc	1 257 57                        ## vmm/guest/pid1.c:257:57
	movl	%eax, -84(%rbp)
	.loc	1 257 3                         ## vmm/guest/pid1.c:257:3
	jmp	LBB1_20
Ltmp29:
LBB1_41:                                ##   in Loop: Header=BB1_17 Depth=1
	.loc	1 264 7 is_stmt 1               ## vmm/guest/pid1.c:264:7
	cmpl	$0, -60(%rbp)
	.loc	1 264 13 is_stmt 0              ## vmm/guest/pid1.c:264:13
	je	LBB1_45
## %bb.42:                              ##   in Loop: Header=BB1_17 Depth=1
	.loc	1 264 18                        ## vmm/guest/pid1.c:264:18
	movl	-56(%rbp), %eax
	.loc	1 264 24                        ## vmm/guest/pid1.c:264:24
	andl	$128, %eax
	cmpl	$0, %eax
	.loc	1 264 31                        ## vmm/guest/pid1.c:264:31
	jne	LBB1_45
## %bb.43:                              ##   in Loop: Header=BB1_17 Depth=1
	.loc	1 264 34                        ## vmm/guest/pid1.c:264:34
	callq	_fork_
	.loc	1 264 42                        ## vmm/guest/pid1.c:264:42
	cmpq	$0, %rax
	.loc	1 264 31                        ## vmm/guest/pid1.c:264:31
	jne	LBB1_45
## %bb.44:                              ##   in Loop: Header=BB1_17 Depth=1
Ltmp30:
	.loc	1 265 15 is_stmt 1              ## vmm/guest/pid1.c:265:15
	movl	-56(%rbp), %eax
	.loc	1 265 21 is_stmt 0              ## vmm/guest/pid1.c:265:21
	andl	$256, %eax                      ## imm = 0x100
	.loc	1 265 13                        ## vmm/guest/pid1.c:265:13
	cmpl	$0, %eax
	setne	%al
	xorb	$-1, %al
	.loc	1 265 4                         ## vmm/guest/pid1.c:265:4
	movzbl	%al, %edi
	andl	$1, %edi
	callq	_sign_all
	.loc	1 266 4 is_stmt 1               ## vmm/guest/pid1.c:266:4
	movl	$33554433, %edi                 ## imm = 0x2000001
	xorl	%eax, %eax
	movl	%eax, %r9d
	movq	%r9, %rsi
	movq	%r9, %rdx
	movq	%r9, %rcx
	movq	%r9, %r8
	movq	$0, (%rsp)
	callq	_call
Ltmp31:
LBB1_45:                                ##   in Loop: Header=BB1_17 Depth=1
	.loc	1 268 3                         ## vmm/guest/pid1.c:268:3
	jmp	LBB1_46
LBB1_46:                                ##   Parent Loop BB1_17 Depth=1
                                        ## =>  This Loop Header: Depth=2
                                        ##       Child Loop BB1_47 Depth 3
Ltmp32:
	.loc	1 269 18                        ## vmm/guest/pid1.c:269:18
	leaq	-120(%rbp), %rdi
	xorl	%esi, %esi
	movl	$32, %edx
	callq	_memset
	.loc	1 270 9                         ## vmm/guest/pid1.c:270:9
	movq	L___const.start.wait(%rip), %rax
	movq	%rax, -144(%rbp)
	movq	L___const.start.wait+8(%rip), %rax
	movq	%rax, -136(%rbp)
LBB1_47:                                ##   Parent Loop BB1_17 Depth=1
                                        ##     Parent Loop BB1_46 Depth=2
                                        ## =>    This Inner Loop Header: Depth=3
	.loc	1 271 20                        ## vmm/guest/pid1.c:271:20
	leaq	-64(%rbp), %rdx
	movl	$33554439, %edi                 ## imm = 0x2000007
	movq	$-1, %rsi
	movl	$1, %ecx
	xorl	%eax, %eax
	movl	%eax, %r9d
	movq	%r9, %r8
	movq	$0, (%rsp)
	callq	_call
	movq	%rax, %rcx
	.loc	1 271 18 is_stmt 0              ## vmm/guest/pid1.c:271:18
	movq	%rcx, -80(%rbp)
	.loc	1 271 67                        ## vmm/guest/pid1.c:271:67
	xorl	%eax, %eax
                                        ## kill: def $al killed $al killed $eax
	cmpq	$0, %rcx
	movb	%al, -229(%rbp)                 ## 1-byte Spill
	.loc	1 271 71                        ## vmm/guest/pid1.c:271:71
	jle	LBB1_49
## %bb.48:                              ##   in Loop: Header=BB1_47 Depth=3
	.loc	1 271 74                        ## vmm/guest/pid1.c:271:74
	movq	-80(%rbp), %rax
	.loc	1 271 80                        ## vmm/guest/pid1.c:271:80
	cmpq	-72(%rbp), %rax
	setne	%al
	movb	%al, -229(%rbp)                 ## 1-byte Spill
LBB1_49:                                ##   in Loop: Header=BB1_47 Depth=3
	.loc	1 0 80                          ## vmm/guest/pid1.c:0:80
	movb	-229(%rbp), %al                 ## 1-byte Reload
	.loc	1 271 4                         ## vmm/guest/pid1.c:271:4
	testb	$1, %al
	jne	LBB1_50
	jmp	LBB1_51
LBB1_50:                                ##   in Loop: Header=BB1_47 Depth=3
	jmp	LBB1_47
LBB1_51:                                ##   in Loop: Header=BB1_46 Depth=2
Ltmp33:
	.loc	1 273 8 is_stmt 1               ## vmm/guest/pid1.c:273:8
	movq	-80(%rbp), %rax
	.loc	1 273 14 is_stmt 0              ## vmm/guest/pid1.c:273:14
	cmpq	-72(%rbp), %rax
	.loc	1 273 21                        ## vmm/guest/pid1.c:273:21
	je	LBB1_55
## %bb.52:                              ##   in Loop: Header=BB1_46 Depth=2
	.loc	1 273 24                        ## vmm/guest/pid1.c:273:24
	movq	-16(%rbp), %rsi
	leaq	-120(%rbp), %r8
	leaq	-144(%rbp), %rax
	movl	$33554795, %edi                 ## imm = 0x200016B
	xorl	%ecx, %ecx
                                        ## kill: def $rcx killed $ecx
	movl	$1, %r9d
	movq	%rcx, %rdx
	movq	%rax, (%rsp)
	callq	_call
	.loc	1 273 63                        ## vmm/guest/pid1.c:273:63
	cmpq	$1, %rax
	.loc	1 273 68                        ## vmm/guest/pid1.c:273:68
	jne	LBB1_55
## %bb.53:                              ##   in Loop: Header=BB1_46 Depth=2
	.loc	1 273 79                        ## vmm/guest/pid1.c:273:79
	cmpq	$20, -120(%rbp)
	.loc	1 273 68                        ## vmm/guest/pid1.c:273:68
	je	LBB1_55
## %bb.54:                              ##   in Loop: Header=BB1_46 Depth=2
	.loc	1 274 5 is_stmt 1               ## vmm/guest/pid1.c:274:5
	movq	-72(%rbp), %rsi
	movq	-120(%rbp), %rdx
	movl	$33554469, %edi                 ## imm = 0x2000025
	movl	$1, %ecx
	xorl	%eax, %eax
	movl	%eax, %r9d
	movq	%r9, %r8
	movq	$0, (%rsp)
	callq	_call
Ltmp34:
LBB1_55:                                ##   in Loop: Header=BB1_46 Depth=2
	.loc	1 275 3                         ## vmm/guest/pid1.c:275:3
	jmp	LBB1_56
Ltmp35:
LBB1_56:                                ##   in Loop: Header=BB1_46 Depth=2
	.loc	1 275 16 is_stmt 0              ## vmm/guest/pid1.c:275:16
	xorl	%eax, %eax
                                        ## kill: def $al killed $al killed $eax
	cmpq	$0, -72(%rbp)
	movb	%al, -230(%rbp)                 ## 1-byte Spill
	.loc	1 275 20                        ## vmm/guest/pid1.c:275:20
	jle	LBB1_58
## %bb.57:                              ##   in Loop: Header=BB1_46 Depth=2
	.loc	1 275 23                        ## vmm/guest/pid1.c:275:23
	movq	-80(%rbp), %rax
	.loc	1 275 29                        ## vmm/guest/pid1.c:275:29
	cmpq	-72(%rbp), %rax
	setne	%al
	movb	%al, -230(%rbp)                 ## 1-byte Spill
LBB1_58:                                ##   in Loop: Header=BB1_46 Depth=2
	.loc	1 0 29                          ## vmm/guest/pid1.c:0:29
	movb	-230(%rbp), %al                 ## 1-byte Reload
Ltmp36:
	.loc	1 275 3                         ## vmm/guest/pid1.c:275:3
	testb	$1, %al
	jne	LBB1_46
Ltmp37:
## %bb.59:                              ##   in Loop: Header=BB1_17 Depth=1
	.loc	1 276 7 is_stmt 1               ## vmm/guest/pid1.c:276:7
	movl	-64(%rbp), %eax
	andl	$127, %eax
	cmpl	$0, %eax
	.loc	1 276 25 is_stmt 0              ## vmm/guest/pid1.c:276:25
	jne	LBB1_64
## %bb.60:                              ##   in Loop: Header=BB1_17 Depth=1
	.loc	1 276 28                        ## vmm/guest/pid1.c:276:28
	movl	-64(%rbp), %eax
	movl	%eax, -236(%rbp)                ## 4-byte Spill
	movb	$1, %al
	testb	$1, %al
	jne	LBB1_62
## %bb.61:                              ##   in Loop: Header=BB1_17 Depth=1
	.loc	1 0 28                          ## vmm/guest/pid1.c:0:28
	movl	-236(%rbp), %eax                ## 4-byte Reload
	.loc	1 276 28                        ## vmm/guest/pid1.c:276:28
	movl	%eax, %eax
	movl	%eax, %esi
	leaq	l___unnamed_9(%rip), %rdi
	movl	$8, %edx
	callq	___ubsan_handle_shift_out_of_bounds
LBB1_62:                                ##   in Loop: Header=BB1_17 Depth=1
	.loc	1 0 28                          ## vmm/guest/pid1.c:0:28
	movl	-236(%rbp), %eax                ## 4-byte Reload
	.loc	1 276 28                        ## vmm/guest/pid1.c:276:28
	sarl	$8, %eax
	andl	$255, %eax
	.loc	1 276 48                        ## vmm/guest/pid1.c:276:48
	cmpl	$77, %eax
	.loc	1 276 25                        ## vmm/guest/pid1.c:276:25
	jne	LBB1_64
## %bb.63:                              ##   in Loop: Header=BB1_17 Depth=1
Ltmp38:
	.loc	1 277 4 is_stmt 1               ## vmm/guest/pid1.c:277:4
	leaq	L_.str.3(%rip), %rdi
	xorl	%eax, %eax
	movl	%eax, %esi
	callq	_run
	.loc	1 278 4                         ## vmm/guest/pid1.c:278:4
	movl	$1, %edi
	callq	_handle_all
	.loc	1 279 4                         ## vmm/guest/pid1.c:279:4
	movl	$20, %edi
	xorl	%eax, %eax
	movl	%eax, %esi
	callq	_handle
Ltmp39:
LBB1_64:                                ##   in Loop: Header=BB1_17 Depth=1
	.loc	1 281 2                         ## vmm/guest/pid1.c:281:2
	jmp	LBB1_65
Ltmp40:
LBB1_65:                                ##   in Loop: Header=BB1_17 Depth=1
	.loc	1 250 29                        ## vmm/guest/pid1.c:250:29
	movl	$0, -60(%rbp)
	.loc	1 250 34 is_stmt 0              ## vmm/guest/pid1.c:250:34
	movl	$1000000, %edi                  ## imm = 0xF4240
	callq	_sleep_us
	.loc	1 250 2                         ## vmm/guest/pid1.c:250:2
	jmp	LBB1_17
Ltmp41:
Lfunc_end1:
	.cfi_endproc
                                        ## -- End function
	.p2align	4                               ## -- Begin function call
_call:                                  ## @call
Lfunc_begin2:
	.loc	1 30 0 is_stmt 1                ## vmm/guest/pid1.c:30:0
	.cfi_startproc
## %bb.0:
	pushq	%rbp
	.cfi_def_cfa_offset 16
	.cfi_offset %rbp, -16
	movq	%rsp, %rbp
	.cfi_def_cfa_register %rbp
	subq	$112, %rsp
	movq	16(%rbp), %rax
	movq	%rdi, -8(%rbp)
	movq	%rsi, -16(%rbp)
	movq	%rdx, -24(%rbp)
	movq	%rcx, -32(%rbp)
	movq	%r8, -40(%rbp)
	movq	%r9, -48(%rbp)
Ltmp42:
	.loc	1 31 37 prologue_end            ## vmm/guest/pid1.c:31:37
	movq	-40(%rbp), %rax
	.loc	1 31 16 is_stmt 0               ## vmm/guest/pid1.c:31:16
	movq	%rax, -56(%rbp)
	.loc	1 31 59                         ## vmm/guest/pid1.c:31:59
	movq	-48(%rbp), %rax
	.loc	1 31 40                         ## vmm/guest/pid1.c:31:40
	movq	%rax, -64(%rbp)
	.loc	1 31 81                         ## vmm/guest/pid1.c:31:81
	movq	16(%rbp), %rax
	.loc	1 31 62                         ## vmm/guest/pid1.c:31:62
	movq	%rax, -72(%rbp)
	.loc	1 33 2 is_stmt 1                ## vmm/guest/pid1.c:33:2
	movq	-8(%rbp), %rax
	movq	-32(%rbp), %rdx
	movq	-56(%rbp), %r10
	movq	-64(%rbp), %r8
	movq	-72(%rbp), %r9
	.loc	1 34 25                         ## vmm/guest/pid1.c:34:25
	movq	-16(%rbp), %rdi
	.loc	1 34 33 is_stmt 0               ## vmm/guest/pid1.c:34:33
	movq	-24(%rbp), %rsi
	.loc	1 33 2 is_stmt 1                ## vmm/guest/pid1.c:33:2
	## InlineAsm Start
	syscall
	setb	%sil
	## InlineAsm End
	movb	%sil, -74(%rbp)                 ## 1-byte Spill
	movq	%rax, %rcx
	movb	-74(%rbp), %al                  ## 1-byte Reload
	movq	%rcx, -8(%rbp)
	movb	%al, -73(%rbp)
	movq	%rdx, -32(%rbp)
	movq	%r10, -56(%rbp)
	movq	%r8, -64(%rbp)
	movq	%r9, -72(%rbp)
	.loc	1 35 9                          ## vmm/guest/pid1.c:35:9
	movzbl	-73(%rbp), %eax
	cmpl	$0, %eax
	je	LBB2_4
## %bb.1:
	.loc	1 35 19 is_stmt 0               ## vmm/guest/pid1.c:35:19
	movq	-8(%rbp), %rcx
	movq	%rcx, -96(%rbp)                 ## 8-byte Spill
	.loc	1 35 18                         ## vmm/guest/pid1.c:35:18
	xorl	%eax, %eax
                                        ## kill: def $rax killed $eax
	subq	%rcx, %rax
	movq	%rax, -88(%rbp)                 ## 8-byte Spill
	seto	%al
	xorb	$-1, %al
	testb	$1, %al
	jne	LBB2_3
## %bb.2:
	.loc	1 0 18                          ## vmm/guest/pid1.c:0:18
	movq	-96(%rbp), %rsi                 ## 8-byte Reload
	.loc	1 35 18                         ## vmm/guest/pid1.c:35:18
	leaq	l___unnamed_10(%rip), %rdi
	callq	___ubsan_handle_negate_overflow
LBB2_3:
	.loc	1 0 18                          ## vmm/guest/pid1.c:0:18
	movq	-88(%rbp), %rax                 ## 8-byte Reload
	movq	%rax, -104(%rbp)                ## 8-byte Spill
	.loc	1 35 9                          ## vmm/guest/pid1.c:35:9
	jmp	LBB2_5
LBB2_4:
	.loc	1 35 28                         ## vmm/guest/pid1.c:35:28
	movq	-8(%rbp), %rax
	movq	%rax, -104(%rbp)                ## 8-byte Spill
LBB2_5:
	.loc	1 0 28                          ## vmm/guest/pid1.c:0:28
	movq	-104(%rbp), %rax                ## 8-byte Reload
	.loc	1 35 2 epilogue_begin           ## vmm/guest/pid1.c:35:2
	addq	$112, %rsp
	popq	%rbp
	retq
Ltmp43:
Lfunc_end2:
	.cfi_endproc
                                        ## -- End function
	.p2align	4                               ## -- Begin function handle_all
_handle_all:                            ## @handle_all
Lfunc_begin3:
	.loc	1 55 0 is_stmt 1                ## vmm/guest/pid1.c:55:0
	.cfi_startproc
## %bb.0:
	pushq	%rbp
	.cfi_def_cfa_offset 16
	.cfi_offset %rbp, -16
	movq	%rsp, %rbp
	.cfi_def_cfa_register %rbp
	subq	$32, %rsp
	movq	%rdi, -8(%rbp)
Ltmp44:
	.loc	1 56 11 prologue_end            ## vmm/guest/pid1.c:56:11
	movl	$1, -12(%rbp)
LBB3_1:                                 ## =>This Inner Loop Header: Depth=1
Ltmp45:
	.loc	1 56 24 is_stmt 0               ## vmm/guest/pid1.c:56:24
	cmpl	$32, -12(%rbp)
Ltmp46:
	.loc	1 56 2                          ## vmm/guest/pid1.c:56:2
	jge	LBB3_9
## %bb.2:                               ##   in Loop: Header=BB3_1 Depth=1
Ltmp47:
	.loc	1 57 11 is_stmt 1               ## vmm/guest/pid1.c:57:11
	cmpl	$9, -12(%rbp)
	.loc	1 57 22 is_stmt 0               ## vmm/guest/pid1.c:57:22
	je	LBB3_5
## %bb.3:                               ##   in Loop: Header=BB3_1 Depth=1
	.loc	1 57 29                         ## vmm/guest/pid1.c:57:29
	cmpl	$17, -12(%rbp)
	.loc	1 57 22                         ## vmm/guest/pid1.c:57:22
	je	LBB3_5
## %bb.4:                               ##   in Loop: Header=BB3_1 Depth=1
	.loc	1 58 11 is_stmt 1               ## vmm/guest/pid1.c:58:11
	movl	-12(%rbp), %edi
	.loc	1 58 16 is_stmt 0               ## vmm/guest/pid1.c:58:16
	movq	-8(%rbp), %rsi
	.loc	1 58 4                          ## vmm/guest/pid1.c:58:4
	callq	_handle
LBB3_5:                                 ##   in Loop: Header=BB3_1 Depth=1
	.loc	1 57 32 is_stmt 1               ## vmm/guest/pid1.c:57:32
	jmp	LBB3_6
Ltmp48:
LBB3_6:                                 ##   in Loop: Header=BB3_1 Depth=1
	.loc	1 56 35                         ## vmm/guest/pid1.c:56:35
	movl	-12(%rbp), %eax
	movl	%eax, -20(%rbp)                 ## 4-byte Spill
	incl	%eax
	movl	%eax, -16(%rbp)                 ## 4-byte Spill
	seto	%al
	xorb	$-1, %al
	testb	$1, %al
	jne	LBB3_8
## %bb.7:                               ##   in Loop: Header=BB3_1 Depth=1
	.loc	1 0 35 is_stmt 0                ## vmm/guest/pid1.c:0:35
	movl	-20(%rbp), %eax                 ## 4-byte Reload
	.loc	1 56 35                         ## vmm/guest/pid1.c:56:35
	movl	%eax, %eax
	movl	%eax, %esi
	leaq	l___unnamed_11(%rip), %rdi
	movl	$1, %edx
	callq	___ubsan_handle_add_overflow
LBB3_8:                                 ##   in Loop: Header=BB3_1 Depth=1
	.loc	1 0 35                          ## vmm/guest/pid1.c:0:35
	movl	-16(%rbp), %eax                 ## 4-byte Reload
	.loc	1 56 35                         ## vmm/guest/pid1.c:56:35
	movl	%eax, -12(%rbp)
	.loc	1 56 2                          ## vmm/guest/pid1.c:56:2
	jmp	LBB3_1
Ltmp49:
LBB3_9:
	.loc	1 59 1 epilogue_begin is_stmt 1 ## vmm/guest/pid1.c:59:1
	addq	$32, %rsp
	popq	%rbp
	retq
Ltmp50:
Lfunc_end3:
	.cfi_endproc
                                        ## -- End function
	.p2align	4                               ## -- Begin function handle
_handle:                                ## @handle
Lfunc_begin4:
	.loc	1 49 0                          ## vmm/guest/pid1.c:49:0
	.cfi_startproc
## %bb.0:
	pushq	%rbp
	.cfi_def_cfa_offset 16
	.cfi_offset %rbp, -16
	movq	%rsp, %rbp
	.cfi_def_cfa_register %rbp
	subq	$64, %rsp
	movq	___stack_chk_guard@GOTPCREL(%rip), %rax
	movq	(%rax), %rax
	movq	%rax, -8(%rbp)
	movl	%edi, -36(%rbp)
	movq	%rsi, -48(%rbp)
Ltmp51:
	.loc	1 50 73 prologue_end            ## vmm/guest/pid1.c:50:73
	movq	-48(%rbp), %rax
	.loc	1 50 72 is_stmt 0               ## vmm/guest/pid1.c:50:72
	movq	%rax, -32(%rbp)
	movq	$0, -24(%rbp)
	movl	$0, -16(%rbp)
	movl	$0, -12(%rbp)
	.loc	1 51 2 is_stmt 1                ## vmm/guest/pid1.c:51:2
	movslq	-36(%rbp), %rsi
	leaq	-32(%rbp), %rdx
	movl	$33554478, %edi                 ## imm = 0x200002E
	xorl	%eax, %eax
	movl	%eax, %r9d
	movq	%r9, %rcx
	movq	%r9, %r8
	movq	$0, (%rsp)
	callq	_call
	.loc	1 52 1                          ## vmm/guest/pid1.c:52:1
	movq	___stack_chk_guard@GOTPCREL(%rip), %rax
	movq	(%rax), %rax
	movq	-8(%rbp), %rcx
	cmpq	%rcx, %rax
	jne	LBB4_2
## %bb.1:
	.loc	1 52 1 epilogue_begin is_stmt 0 ## vmm/guest/pid1.c:52:1
	addq	$64, %rsp
	popq	%rbp
	retq
LBB4_2:
	.loc	1 0 0                           ## vmm/guest/pid1.c:0:0
	callq	___stack_chk_fail
Ltmp52:
Lfunc_end4:
	.cfi_endproc
                                        ## -- End function
	.p2align	4                               ## -- Begin function choice
_choice:                                ## @choice
Lfunc_begin5:
	.loc	1 76 0 is_stmt 1                ## vmm/guest/pid1.c:76:0
	.cfi_startproc
## %bb.0:
	pushq	%rbp
	.cfi_def_cfa_offset 16
	.cfi_offset %rbp, -16
	movq	%rsp, %rbp
	.cfi_def_cfa_register %rbp
	subq	$320, %rsp                      ## imm = 0x140
	movq	___stack_chk_guard@GOTPCREL(%rip), %rax
	movq	(%rax), %rax
	movq	%rax, -8(%rbp)
	movq	%rdi, -32(%rbp)
	movl	%esi, -36(%rbp)
Ltmp53:
	.loc	1 78 9 prologue_end             ## vmm/guest/pid1.c:78:9
	movq	$1023, -16(%rbp)                ## imm = 0x3FF
	.loc	1 80 2                          ## vmm/guest/pid1.c:80:2
	leaq	-16(%rbp), %r8
	movl	$33554706, %edi                 ## imm = 0x2000112
	leaq	_choice.bootargs(%rip), %rsi
	movl	$13, %edx
	leaq	_choice.args(%rip), %rcx
	xorl	%eax, %eax
	movl	%eax, %r9d
	movq	$0, (%rsp)
	callq	_call
Ltmp54:
	.loc	1 81 19                         ## vmm/guest/pid1.c:81:19
	leaq	_choice.args(%rip), %rax
	movq	%rax, -48(%rbp)
LBB5_1:                                 ## =>This Loop Header: Depth=1
                                        ##     Child Loop BB5_5 Depth 2
Ltmp55:
	.loc	1 81 30 is_stmt 0               ## vmm/guest/pid1.c:81:30
	movq	-48(%rbp), %rax
	movq	%rax, -80(%rbp)                 ## 8-byte Spill
	.loc	1 81 29                         ## vmm/guest/pid1.c:81:29
	cmpq	$0, %rax
	jne	LBB5_3
## %bb.2:                               ##   in Loop: Header=BB5_1 Depth=1
	.loc	1 0 29                          ## vmm/guest/pid1.c:0:29
	movq	-80(%rbp), %rsi                 ## 8-byte Reload
	.loc	1 81 29                         ## vmm/guest/pid1.c:81:29
	leaq	l___unnamed_12(%rip), %rdi
	callq	___ubsan_handle_type_mismatch_v1
Ltmp56:
LBB5_3:                                 ##   in Loop: Header=BB5_1 Depth=1
	.loc	1 0 29                          ## vmm/guest/pid1.c:0:29
	movq	-80(%rbp), %rax                 ## 8-byte Reload
	.loc	1 81 2                          ## vmm/guest/pid1.c:81:2
	cmpb	$0, (%rax)
	je	LBB5_52
## %bb.4:                               ##   in Loop: Header=BB5_1 Depth=1
Ltmp57:
	.loc	1 82 19 is_stmt 1               ## vmm/guest/pid1.c:82:19
	movq	-32(%rbp), %rax
	.loc	1 82 15 is_stmt 0               ## vmm/guest/pid1.c:82:15
	movq	%rax, -56(%rbp)
	.loc	1 82 30                         ## vmm/guest/pid1.c:82:30
	movq	-48(%rbp), %rax
	.loc	1 82 26                         ## vmm/guest/pid1.c:82:26
	movq	%rax, -64(%rbp)
LBB5_5:                                 ##   Parent Loop BB5_1 Depth=1
                                        ## =>  This Inner Loop Header: Depth=2
	.loc	1 83 11 is_stmt 1               ## vmm/guest/pid1.c:83:11
	movq	-56(%rbp), %rax
	movq	%rax, -88(%rbp)                 ## 8-byte Spill
	.loc	1 83 10 is_stmt 0               ## vmm/guest/pid1.c:83:10
	cmpq	$0, %rax
	jne	LBB5_7
## %bb.6:                               ##   in Loop: Header=BB5_5 Depth=2
	.loc	1 0 10                          ## vmm/guest/pid1.c:0:10
	movq	-88(%rbp), %rsi                 ## 8-byte Reload
	.loc	1 83 10                         ## vmm/guest/pid1.c:83:10
	leaq	l___unnamed_13(%rip), %rdi
	callq	___ubsan_handle_type_mismatch_v1
LBB5_7:                                 ##   in Loop: Header=BB5_5 Depth=2
	.loc	1 0 10                          ## vmm/guest/pid1.c:0:10
	movq	-88(%rbp), %rax                 ## 8-byte Reload
	.loc	1 83 10                         ## vmm/guest/pid1.c:83:10
	movsbl	(%rax), %ecx
	xorl	%eax, %eax
                                        ## kill: def $al killed $al killed $eax
	cmpl	$0, %ecx
	movb	%al, -89(%rbp)                  ## 1-byte Spill
	.loc	1 83 13                         ## vmm/guest/pid1.c:83:13
	je	LBB5_13
## %bb.8:                               ##   in Loop: Header=BB5_5 Depth=2
	.loc	1 83 17                         ## vmm/guest/pid1.c:83:17
	movq	-56(%rbp), %rax
	movq	%rax, -104(%rbp)                ## 8-byte Spill
	.loc	1 83 16                         ## vmm/guest/pid1.c:83:16
	cmpq	$0, %rax
	jne	LBB5_10
## %bb.9:                               ##   in Loop: Header=BB5_5 Depth=2
	.loc	1 0 16                          ## vmm/guest/pid1.c:0:16
	movq	-104(%rbp), %rsi                ## 8-byte Reload
	.loc	1 83 16                         ## vmm/guest/pid1.c:83:16
	leaq	l___unnamed_14(%rip), %rdi
	callq	___ubsan_handle_type_mismatch_v1
LBB5_10:                                ##   in Loop: Header=BB5_5 Depth=2
	.loc	1 0 16                          ## vmm/guest/pid1.c:0:16
	movq	-104(%rbp), %rax                ## 8-byte Reload
	.loc	1 83 16                         ## vmm/guest/pid1.c:83:16
	movsbl	(%rax), %eax
	movl	%eax, -116(%rbp)                ## 4-byte Spill
	.loc	1 83 23                         ## vmm/guest/pid1.c:83:23
	movq	-64(%rbp), %rax
	movq	%rax, -112(%rbp)                ## 8-byte Spill
	.loc	1 83 22                         ## vmm/guest/pid1.c:83:22
	cmpq	$0, %rax
	jne	LBB5_12
## %bb.11:                              ##   in Loop: Header=BB5_5 Depth=2
	.loc	1 0 22                          ## vmm/guest/pid1.c:0:22
	movq	-112(%rbp), %rsi                ## 8-byte Reload
	.loc	1 83 22                         ## vmm/guest/pid1.c:83:22
	leaq	l___unnamed_15(%rip), %rdi
	callq	___ubsan_handle_type_mismatch_v1
LBB5_12:                                ##   in Loop: Header=BB5_5 Depth=2
	.loc	1 0 22                          ## vmm/guest/pid1.c:0:22
	movl	-116(%rbp), %eax                ## 4-byte Reload
	movq	-112(%rbp), %rcx                ## 8-byte Reload
	.loc	1 83 22                         ## vmm/guest/pid1.c:83:22
	movsbl	(%rcx), %ecx
	.loc	1 83 19                         ## vmm/guest/pid1.c:83:19
	cmpl	%ecx, %eax
	sete	%al
	movb	%al, -89(%rbp)                  ## 1-byte Spill
LBB5_13:                                ##   in Loop: Header=BB5_5 Depth=2
	.loc	1 0 19                          ## vmm/guest/pid1.c:0:19
	movb	-89(%rbp), %al                  ## 1-byte Reload
	.loc	1 83 3                          ## vmm/guest/pid1.c:83:3
	testb	$1, %al
	jne	LBB5_14
	jmp	LBB5_19
LBB5_14:                                ##   in Loop: Header=BB5_5 Depth=2
	.loc	1 84 5 is_stmt 1                ## vmm/guest/pid1.c:84:5
	movq	-56(%rbp), %rdx
	movq	%rdx, -144(%rbp)                ## 8-byte Spill
	testq	%rdx, %rdx
	setne	%al
	movq	%rdx, %rcx
	incq	%rcx
	movq	%rcx, -136(%rbp)                ## 8-byte Spill
	movq	%rcx, -128(%rbp)                ## 8-byte Spill
	setne	%sil
	xorb	%sil, %al
	xorb	$1, %al
	cmpq	%rdx, %rcx
	setae	%cl
	andb	$-1, %cl
	andb	%cl, %al
	testb	$1, %al
	jne	LBB5_16
## %bb.15:                              ##   in Loop: Header=BB5_5 Depth=2
	.loc	1 0 5 is_stmt 0                 ## vmm/guest/pid1.c:0:5
	movq	-128(%rbp), %rdx                ## 8-byte Reload
	movq	-144(%rbp), %rsi                ## 8-byte Reload
	.loc	1 84 5                          ## vmm/guest/pid1.c:84:5
	leaq	l___unnamed_16(%rip), %rdi
	callq	___ubsan_handle_pointer_overflow
LBB5_16:                                ##   in Loop: Header=BB5_5 Depth=2
	.loc	1 0 5                           ## vmm/guest/pid1.c:0:5
	movq	-136(%rbp), %rax                ## 8-byte Reload
	.loc	1 84 5                          ## vmm/guest/pid1.c:84:5
	movq	%rax, -56(%rbp)
	.loc	1 84 10                         ## vmm/guest/pid1.c:84:10
	movq	-64(%rbp), %rdx
	movq	%rdx, -168(%rbp)                ## 8-byte Spill
	testq	%rdx, %rdx
	setne	%al
	movq	%rdx, %rcx
	incq	%rcx
	movq	%rcx, -160(%rbp)                ## 8-byte Spill
	movq	%rcx, -152(%rbp)                ## 8-byte Spill
	setne	%sil
	xorb	%sil, %al
	xorb	$1, %al
	cmpq	%rdx, %rcx
	setae	%cl
	andb	$-1, %cl
	andb	%cl, %al
	testb	$1, %al
	jne	LBB5_18
## %bb.17:                              ##   in Loop: Header=BB5_5 Depth=2
	.loc	1 0 10                          ## vmm/guest/pid1.c:0:10
	movq	-152(%rbp), %rdx                ## 8-byte Reload
	movq	-168(%rbp), %rsi                ## 8-byte Reload
	.loc	1 84 10                         ## vmm/guest/pid1.c:84:10
	leaq	l___unnamed_17(%rip), %rdi
	callq	___ubsan_handle_pointer_overflow
LBB5_18:                                ##   in Loop: Header=BB5_5 Depth=2
	.loc	1 0 10                          ## vmm/guest/pid1.c:0:10
	movq	-160(%rbp), %rax                ## 8-byte Reload
	.loc	1 84 10                         ## vmm/guest/pid1.c:84:10
	movq	%rax, -64(%rbp)
	.loc	1 83 3 is_stmt 1                ## vmm/guest/pid1.c:83:3
	jmp	LBB5_5
LBB5_19:                                ##   in Loop: Header=BB5_1 Depth=1
	.loc	1 85 7                          ## vmm/guest/pid1.c:85:7
	movl	$0, -68(%rbp)
Ltmp58:
	.loc	1 86 8                          ## vmm/guest/pid1.c:86:8
	movq	-56(%rbp), %rax
	movq	%rax, -176(%rbp)                ## 8-byte Spill
	.loc	1 86 7 is_stmt 0                ## vmm/guest/pid1.c:86:7
	cmpq	$0, %rax
	jne	LBB5_21
## %bb.20:                              ##   in Loop: Header=BB5_1 Depth=1
	.loc	1 0 7                           ## vmm/guest/pid1.c:0:7
	movq	-176(%rbp), %rsi                ## 8-byte Reload
	.loc	1 86 7                          ## vmm/guest/pid1.c:86:7
	leaq	l___unnamed_18(%rip), %rdi
	callq	___ubsan_handle_type_mismatch_v1
LBB5_21:                                ##   in Loop: Header=BB5_1 Depth=1
	.loc	1 0 7                           ## vmm/guest/pid1.c:0:7
	movq	-176(%rbp), %rax                ## 8-byte Reload
	.loc	1 86 7                          ## vmm/guest/pid1.c:86:7
	movsbl	(%rax), %eax
	cmpl	$0, %eax
	.loc	1 86 10                         ## vmm/guest/pid1.c:86:10
	jne	LBB5_28
## %bb.22:                              ##   in Loop: Header=BB5_1 Depth=1
	.loc	1 86 14                         ## vmm/guest/pid1.c:86:14
	movq	-64(%rbp), %rax
	movq	%rax, -184(%rbp)                ## 8-byte Spill
	.loc	1 86 13                         ## vmm/guest/pid1.c:86:13
	cmpq	$0, %rax
	jne	LBB5_24
## %bb.23:                              ##   in Loop: Header=BB5_1 Depth=1
	.loc	1 0 13                          ## vmm/guest/pid1.c:0:13
	movq	-184(%rbp), %rsi                ## 8-byte Reload
	.loc	1 86 13                         ## vmm/guest/pid1.c:86:13
	leaq	l___unnamed_19(%rip), %rdi
	callq	___ubsan_handle_type_mismatch_v1
LBB5_24:                                ##   in Loop: Header=BB5_1 Depth=1
	.loc	1 0 13                          ## vmm/guest/pid1.c:0:13
	movq	-184(%rbp), %rax                ## 8-byte Reload
	.loc	1 86 13                         ## vmm/guest/pid1.c:86:13
	movsbl	(%rax), %eax
	.loc	1 86 16                         ## vmm/guest/pid1.c:86:16
	cmpl	$48, %eax
	.loc	1 86 22                         ## vmm/guest/pid1.c:86:22
	jl	LBB5_28
## %bb.25:                              ##   in Loop: Header=BB5_1 Depth=1
	.loc	1 86 26                         ## vmm/guest/pid1.c:86:26
	movq	-64(%rbp), %rax
	movq	%rax, -192(%rbp)                ## 8-byte Spill
	.loc	1 86 25                         ## vmm/guest/pid1.c:86:25
	cmpq	$0, %rax
	jne	LBB5_27
## %bb.26:                              ##   in Loop: Header=BB5_1 Depth=1
	.loc	1 0 25                          ## vmm/guest/pid1.c:0:25
	movq	-192(%rbp), %rsi                ## 8-byte Reload
	.loc	1 86 25                         ## vmm/guest/pid1.c:86:25
	leaq	l___unnamed_20(%rip), %rdi
	callq	___ubsan_handle_type_mismatch_v1
LBB5_27:                                ##   in Loop: Header=BB5_1 Depth=1
	.loc	1 0 25                          ## vmm/guest/pid1.c:0:25
	movq	-192(%rbp), %rax                ## 8-byte Reload
	.loc	1 86 25                         ## vmm/guest/pid1.c:86:25
	movsbl	(%rax), %eax
	.loc	1 86 28                         ## vmm/guest/pid1.c:86:28
	cmpl	$57, %eax
	.loc	1 86 22                         ## vmm/guest/pid1.c:86:22
	jle	LBB5_29
LBB5_28:                                ##   in Loop: Header=BB5_1 Depth=1
	.loc	1 87 4 is_stmt 1                ## vmm/guest/pid1.c:87:4
	jmp	LBB5_49
Ltmp59:
LBB5_29:
	.loc	1 88 3                          ## vmm/guest/pid1.c:88:3
	jmp	LBB5_30
LBB5_30:                                ## =>This Inner Loop Header: Depth=1
	.loc	1 88 11 is_stmt 0               ## vmm/guest/pid1.c:88:11
	movq	-64(%rbp), %rax
	movq	%rax, -200(%rbp)                ## 8-byte Spill
	.loc	1 88 10                         ## vmm/guest/pid1.c:88:10
	cmpq	$0, %rax
	jne	LBB5_32
## %bb.31:                              ##   in Loop: Header=BB5_30 Depth=1
	.loc	1 0 10                          ## vmm/guest/pid1.c:0:10
	movq	-200(%rbp), %rsi                ## 8-byte Reload
	.loc	1 88 10                         ## vmm/guest/pid1.c:88:10
	leaq	l___unnamed_21(%rip), %rdi
	callq	___ubsan_handle_type_mismatch_v1
LBB5_32:                                ##   in Loop: Header=BB5_30 Depth=1
	.loc	1 0 10                          ## vmm/guest/pid1.c:0:10
	movq	-200(%rbp), %rax                ## 8-byte Reload
	.loc	1 88 10                         ## vmm/guest/pid1.c:88:10
	movsbl	(%rax), %ecx
	.loc	1 88 13                         ## vmm/guest/pid1.c:88:13
	xorl	%eax, %eax
                                        ## kill: def $al killed $al killed $eax
	cmpl	$48, %ecx
	movb	%al, -201(%rbp)                 ## 1-byte Spill
	.loc	1 88 20                         ## vmm/guest/pid1.c:88:20
	jl	LBB5_36
## %bb.33:                              ##   in Loop: Header=BB5_30 Depth=1
	.loc	1 88 24                         ## vmm/guest/pid1.c:88:24
	movq	-64(%rbp), %rax
	movq	%rax, -216(%rbp)                ## 8-byte Spill
	.loc	1 88 23                         ## vmm/guest/pid1.c:88:23
	cmpq	$0, %rax
	jne	LBB5_35
## %bb.34:                              ##   in Loop: Header=BB5_30 Depth=1
	.loc	1 0 23                          ## vmm/guest/pid1.c:0:23
	movq	-216(%rbp), %rsi                ## 8-byte Reload
	.loc	1 88 23                         ## vmm/guest/pid1.c:88:23
	leaq	l___unnamed_22(%rip), %rdi
	callq	___ubsan_handle_type_mismatch_v1
LBB5_35:                                ##   in Loop: Header=BB5_30 Depth=1
	.loc	1 0 23                          ## vmm/guest/pid1.c:0:23
	movq	-216(%rbp), %rax                ## 8-byte Reload
	.loc	1 88 23                         ## vmm/guest/pid1.c:88:23
	movsbl	(%rax), %eax
	.loc	1 88 26                         ## vmm/guest/pid1.c:88:26
	cmpl	$57, %eax
	setle	%al
	movb	%al, -201(%rbp)                 ## 1-byte Spill
LBB5_36:                                ##   in Loop: Header=BB5_30 Depth=1
	.loc	1 0 26                          ## vmm/guest/pid1.c:0:26
	movb	-201(%rbp), %al                 ## 1-byte Reload
	.loc	1 88 3                          ## vmm/guest/pid1.c:88:3
	testb	$1, %al
	jne	LBB5_37
	jmp	LBB5_48
LBB5_37:                                ##   in Loop: Header=BB5_30 Depth=1
	.loc	1 89 8 is_stmt 1                ## vmm/guest/pid1.c:89:8
	movl	-68(%rbp), %eax
	movl	%eax, -224(%rbp)                ## 4-byte Spill
	.loc	1 89 10 is_stmt 0               ## vmm/guest/pid1.c:89:10
	movl	$10, %ecx
	imull	%ecx, %eax
	movl	%eax, -220(%rbp)                ## 4-byte Spill
	seto	%al
	xorb	$-1, %al
	testb	$1, %al
	jne	LBB5_39
## %bb.38:                              ##   in Loop: Header=BB5_30 Depth=1
	.loc	1 0 10                          ## vmm/guest/pid1.c:0:10
	movl	-224(%rbp), %eax                ## 4-byte Reload
	.loc	1 89 10                         ## vmm/guest/pid1.c:89:10
	movl	%eax, %eax
	movl	%eax, %esi
	leaq	l___unnamed_23(%rip), %rdi
	movl	$10, %edx
	callq	___ubsan_handle_mul_overflow
LBB5_39:                                ##   in Loop: Header=BB5_30 Depth=1
	.loc	1 89 19                         ## vmm/guest/pid1.c:89:19
	movq	-64(%rbp), %rdx
	movq	%rdx, -256(%rbp)                ## 8-byte Spill
	movq	%rdx, %rax
	movq	%rax, -248(%rbp)                ## 8-byte Spill
	testq	%rdx, %rdx
	setne	%al
	movq	%rdx, %rcx
	incq	%rcx
	movq	%rcx, -240(%rbp)                ## 8-byte Spill
	movq	%rcx, -232(%rbp)                ## 8-byte Spill
	setne	%sil
	xorb	%sil, %al
	xorb	$1, %al
	cmpq	%rdx, %rcx
	setae	%cl
	andb	$-1, %cl
	andb	%cl, %al
	testb	$1, %al
	jne	LBB5_41
## %bb.40:                              ##   in Loop: Header=BB5_30 Depth=1
	.loc	1 0 19                          ## vmm/guest/pid1.c:0:19
	movq	-232(%rbp), %rdx                ## 8-byte Reload
	movq	-256(%rbp), %rsi                ## 8-byte Reload
	.loc	1 89 19                         ## vmm/guest/pid1.c:89:19
	leaq	l___unnamed_24(%rip), %rdi
	callq	___ubsan_handle_pointer_overflow
LBB5_41:                                ##   in Loop: Header=BB5_30 Depth=1
	.loc	1 0 19                          ## vmm/guest/pid1.c:0:19
	movq	-248(%rbp), %rax                ## 8-byte Reload
	movq	-240(%rbp), %rcx                ## 8-byte Reload
	.loc	1 89 19                         ## vmm/guest/pid1.c:89:19
	movq	%rcx, -64(%rbp)
	.loc	1 89 17                         ## vmm/guest/pid1.c:89:17
	cmpq	$0, %rax
	jne	LBB5_43
## %bb.42:                              ##   in Loop: Header=BB5_30 Depth=1
	.loc	1 0 17                          ## vmm/guest/pid1.c:0:17
	movq	-248(%rbp), %rsi                ## 8-byte Reload
	.loc	1 89 17                         ## vmm/guest/pid1.c:89:17
	leaq	l___unnamed_25(%rip), %rdi
	callq	___ubsan_handle_type_mismatch_v1
LBB5_43:                                ##   in Loop: Header=BB5_30 Depth=1
	.loc	1 0 17                          ## vmm/guest/pid1.c:0:17
	movl	-220(%rbp), %eax                ## 4-byte Reload
	movq	-248(%rbp), %rcx                ## 8-byte Reload
	.loc	1 89 17                         ## vmm/guest/pid1.c:89:17
	movsbl	(%rcx), %ecx
	movl	%ecx, -264(%rbp)                ## 4-byte Spill
	.loc	1 89 15                         ## vmm/guest/pid1.c:89:15
	addl	%ecx, %eax
	movl	%eax, -260(%rbp)                ## 4-byte Spill
	seto	%al
	xorb	$-1, %al
	testb	$1, %al
	jne	LBB5_45
## %bb.44:                              ##   in Loop: Header=BB5_30 Depth=1
	.loc	1 0 15                          ## vmm/guest/pid1.c:0:15
	movl	-264(%rbp), %eax                ## 4-byte Reload
	movl	-220(%rbp), %ecx                ## 4-byte Reload
	.loc	1 89 15                         ## vmm/guest/pid1.c:89:15
	movl	%ecx, %ecx
	movl	%ecx, %esi
	movl	%eax, %eax
	movl	%eax, %edx
	leaq	l___unnamed_26(%rip), %rdi
	callq	___ubsan_handle_add_overflow
LBB5_45:                                ##   in Loop: Header=BB5_30 Depth=1
	.loc	1 0 15                          ## vmm/guest/pid1.c:0:15
	movl	-260(%rbp), %eax                ## 4-byte Reload
	.loc	1 89 22                         ## vmm/guest/pid1.c:89:22
	subl	$48, %eax
	movl	%eax, -268(%rbp)                ## 4-byte Spill
	seto	%al
	xorb	$-1, %al
	testb	$1, %al
	jne	LBB5_47
## %bb.46:                              ##   in Loop: Header=BB5_30 Depth=1
	.loc	1 0 22                          ## vmm/guest/pid1.c:0:22
	movl	-260(%rbp), %eax                ## 4-byte Reload
	.loc	1 89 22                         ## vmm/guest/pid1.c:89:22
	movl	%eax, %eax
	movl	%eax, %esi
	leaq	l___unnamed_27(%rip), %rdi
	movl	$48, %edx
	callq	___ubsan_handle_sub_overflow
LBB5_47:                                ##   in Loop: Header=BB5_30 Depth=1
	.loc	1 0 22                          ## vmm/guest/pid1.c:0:22
	movl	-268(%rbp), %eax                ## 4-byte Reload
	.loc	1 89 6                          ## vmm/guest/pid1.c:89:6
	movl	%eax, -68(%rbp)
	.loc	1 88 3 is_stmt 1                ## vmm/guest/pid1.c:88:3
	jmp	LBB5_30
LBB5_48:
	.loc	1 90 10                         ## vmm/guest/pid1.c:90:10
	movl	-68(%rbp), %eax
	.loc	1 90 3 is_stmt 0                ## vmm/guest/pid1.c:90:3
	movl	%eax, -20(%rbp)
	jmp	LBB5_53
Ltmp60:
LBB5_49:                                ##   in Loop: Header=BB5_1 Depth=1
	.loc	1 81 34 is_stmt 1               ## vmm/guest/pid1.c:81:34
	movq	-48(%rbp), %rdx
	movq	%rdx, -296(%rbp)                ## 8-byte Spill
	testq	%rdx, %rdx
	setne	%al
	movq	%rdx, %rcx
	incq	%rcx
	movq	%rcx, -288(%rbp)                ## 8-byte Spill
	movq	%rcx, -280(%rbp)                ## 8-byte Spill
	setne	%sil
	xorb	%sil, %al
	xorb	$1, %al
	cmpq	%rdx, %rcx
	setae	%cl
	andb	$-1, %cl
	andb	%cl, %al
	testb	$1, %al
	jne	LBB5_51
## %bb.50:                              ##   in Loop: Header=BB5_1 Depth=1
	.loc	1 0 34 is_stmt 0                ## vmm/guest/pid1.c:0:34
	movq	-280(%rbp), %rdx                ## 8-byte Reload
	movq	-296(%rbp), %rsi                ## 8-byte Reload
	.loc	1 81 34                         ## vmm/guest/pid1.c:81:34
	leaq	l___unnamed_28(%rip), %rdi
	callq	___ubsan_handle_pointer_overflow
LBB5_51:                                ##   in Loop: Header=BB5_1 Depth=1
	.loc	1 0 34                          ## vmm/guest/pid1.c:0:34
	movq	-288(%rbp), %rax                ## 8-byte Reload
	.loc	1 81 34                         ## vmm/guest/pid1.c:81:34
	movq	%rax, -48(%rbp)
	.loc	1 81 2                          ## vmm/guest/pid1.c:81:2
	jmp	LBB5_1
Ltmp61:
LBB5_52:
	.loc	1 92 9 is_stmt 1                ## vmm/guest/pid1.c:92:9
	movl	-36(%rbp), %eax
	.loc	1 92 2 is_stmt 0                ## vmm/guest/pid1.c:92:2
	movl	%eax, -20(%rbp)
LBB5_53:
	.loc	1 93 1 is_stmt 1                ## vmm/guest/pid1.c:93:1
	movl	-20(%rbp), %eax
	movl	%eax, -300(%rbp)                ## 4-byte Spill
	movq	___stack_chk_guard@GOTPCREL(%rip), %rax
	movq	(%rax), %rax
	movq	-8(%rbp), %rcx
	cmpq	%rcx, %rax
	jne	LBB5_55
## %bb.54:
	.loc	1 0 1 is_stmt 0                 ## vmm/guest/pid1.c:0:1
	movl	-300(%rbp), %eax                ## 4-byte Reload
	.loc	1 93 1 epilogue_begin           ## vmm/guest/pid1.c:93:1
	addq	$320, %rsp                      ## imm = 0x140
	popq	%rbp
	retq
LBB5_55:
	.loc	1 0 0                           ## vmm/guest/pid1.c:0:0
	callq	___stack_chk_fail
Ltmp62:
Lfunc_end5:
	.cfi_endproc
                                        ## -- End function
	.p2align	4                               ## -- Begin function warm
_warm:                                  ## @warm
Lfunc_begin6:
	.loc	1 103 0 is_stmt 1               ## vmm/guest/pid1.c:103:0
	.cfi_startproc
## %bb.0:
	pushq	%rbp
	.cfi_def_cfa_offset 16
	.cfi_offset %rbp, -16
	movq	%rsp, %rbp
	.cfi_def_cfa_register %rbp
	subq	$800, %rsp                      ## imm = 0x320
	movq	___stack_chk_guard@GOTPCREL(%rip), %rax
	movq	(%rax), %rax
	movq	%rax, -8(%rbp)
	movl	%edi, -52(%rbp)
	movl	%esi, -56(%rbp)
	movl	%edx, -60(%rbp)
Ltmp63:
	.loc	1 105 12 prologue_end           ## vmm/guest/pid1.c:105:12
	movl	$33554437, %edi                 ## imm = 0x2000005
	leaq	L_.str.4(%rip), %rsi
	xorl	%eax, %eax
	movl	%eax, %r9d
	movq	%r9, %rdx
	movq	%r9, %rcx
	movq	%r9, %r8
	movq	$0, (%rsp)
	callq	_call
	.loc	1 105 7 is_stmt 0               ## vmm/guest/pid1.c:105:7
	movq	%rax, -72(%rbp)
	.loc	1 105 55                        ## vmm/guest/pid1.c:105:55
	movq	$-1, -80(%rbp)
	.loc	1 106 14 is_stmt 1              ## vmm/guest/pid1.c:106:14
	cmpq	$0, -72(%rbp)
	.loc	1 106 11 is_stmt 0              ## vmm/guest/pid1.c:106:11
	jge	LBB6_2
## %bb.1:
	xorl	%eax, %eax
                                        ## kill: def $rax killed $eax
	movq	%rax, -152(%rbp)                ## 8-byte Spill
	jmp	LBB6_3
LBB6_2:
	.loc	1 106 24                        ## vmm/guest/pid1.c:106:24
	movq	-72(%rbp), %rsi
	movl	$33554435, %edi                 ## imm = 0x2000003
	leaq	_warm.text(%rip), %rdx
	movl	$65535, %ecx                    ## imm = 0xFFFF
	xorl	%eax, %eax
	movl	%eax, %r9d
	movq	%r9, %r8
	movq	$0, (%rsp)
	callq	_call
	movq	%rax, -152(%rbp)                ## 8-byte Spill
LBB6_3:
	.loc	1 0 24                          ## vmm/guest/pid1.c:0:24
	movq	-152(%rbp), %rax                ## 8-byte Reload
	.loc	1 106 7                         ## vmm/guest/pid1.c:106:7
	movq	%rax, -88(%rbp)
	.loc	1 107 6 is_stmt 1               ## vmm/guest/pid1.c:107:6
	movl	$0, -92(%rbp)
Ltmp64:
	.loc	1 108 13                        ## vmm/guest/pid1.c:108:13
	leaq	_warm.text(%rip), %rax
	movq	%rax, -104(%rbp)
	.loc	1 108 40 is_stmt 0              ## vmm/guest/pid1.c:108:40
	cmpq	$0, -88(%rbp)
	.loc	1 108 38                        ## vmm/guest/pid1.c:108:38
	jle	LBB6_5
## %bb.4:
	.loc	1 108 46                        ## vmm/guest/pid1.c:108:46
	movq	-88(%rbp), %rax
	movq	%rax, -160(%rbp)                ## 8-byte Spill
	.loc	1 108 38                        ## vmm/guest/pid1.c:108:38
	jmp	LBB6_6
LBB6_5:
	xorl	%eax, %eax
                                        ## kill: def $rax killed $eax
	movq	%rax, -160(%rbp)                ## 8-byte Spill
	jmp	LBB6_6
LBB6_6:
	.loc	1 0 38                          ## vmm/guest/pid1.c:0:38
	movq	-160(%rbp), %rax                ## 8-byte Reload
	movq	%rax, -168(%rbp)                ## 8-byte Spill
	.loc	1 108 35                        ## vmm/guest/pid1.c:108:35
	cmpq	$65536, %rax                    ## imm = 0x10000
	jbe	LBB6_8
## %bb.7:
	.loc	1 0 35                          ## vmm/guest/pid1.c:0:35
	movq	-168(%rbp), %rsi                ## 8-byte Reload
	.loc	1 108 35                        ## vmm/guest/pid1.c:108:35
	leaq	l___unnamed_29(%rip), %rdi
	callq	___ubsan_handle_out_of_bounds
LBB6_8:
	.loc	1 0 35                          ## vmm/guest/pid1.c:0:35
	movq	-168(%rbp), %rdi                ## 8-byte Reload
	.loc	1 108 35                        ## vmm/guest/pid1.c:108:35
	leaq	_warm.text(%rip), %rsi
	movq	%rsi, %rcx
	addq	%rdi, %rcx
	movq	%rcx, -184(%rbp)                ## 8-byte Spill
	movq	%rcx, %rax
	movq	%rax, -176(%rbp)                ## 8-byte Spill
	testq	%rcx, %rcx
	setne	%al
	movb	$1, %dl
	subq	%rsi, %rcx
	setae	%sil
	setb	%cl
	testq	%rdi, %rdi
	movzbl	%sil, %esi
	movzbl	%cl, %ecx
	cmovnsl	%esi, %ecx
                                        ## kill: def $cl killed $cl killed $ecx
	andb	%dl, %cl
	andb	%cl, %al
	testb	$1, %al
	jne	LBB6_10
## %bb.9:
	.loc	1 0 35                          ## vmm/guest/pid1.c:0:35
	movq	-184(%rbp), %rdx                ## 8-byte Reload
	.loc	1 108 35                        ## vmm/guest/pid1.c:108:35
	leaq	l___unnamed_30(%rip), %rdi
	leaq	_warm.text(%rip), %rsi
	callq	___ubsan_handle_pointer_overflow
LBB6_10:
	.loc	1 0 35                          ## vmm/guest/pid1.c:0:35
	movq	-176(%rbp), %rax                ## 8-byte Reload
	.loc	1 108 24                        ## vmm/guest/pid1.c:108:24
	movq	%rax, -112(%rbp)
LBB6_11:                                ## =>This Loop Header: Depth=1
                                        ##     Child Loop BB6_13 Depth 2
                                        ##     Child Loop BB6_30 Depth 2
                                        ##     Child Loop BB6_59 Depth 2
                                        ##       Child Loop BB6_61 Depth 3
                                        ##     Child Loop BB6_145 Depth 2
Ltmp65:
	.loc	1 108 54                        ## vmm/guest/pid1.c:108:54
	movq	-104(%rbp), %rax
	.loc	1 108 56                        ## vmm/guest/pid1.c:108:56
	cmpq	-112(%rbp), %rax
Ltmp66:
	.loc	1 108 2                         ## vmm/guest/pid1.c:108:2
	jae	LBB6_170
## %bb.12:                              ##   in Loop: Header=BB6_11 Depth=1
Ltmp67:
	.loc	1 109 16 is_stmt 1              ## vmm/guest/pid1.c:109:16
	movq	-104(%rbp), %rax
	.loc	1 109 9 is_stmt 0               ## vmm/guest/pid1.c:109:9
	movq	%rax, -120(%rbp)
LBB6_13:                                ##   Parent Loop BB6_11 Depth=1
                                        ## =>  This Inner Loop Header: Depth=2
	.loc	1 110 10 is_stmt 1              ## vmm/guest/pid1.c:110:10
	movq	-104(%rbp), %rcx
	.loc	1 110 12 is_stmt 0              ## vmm/guest/pid1.c:110:12
	xorl	%eax, %eax
                                        ## kill: def $al killed $al killed $eax
	cmpq	-112(%rbp), %rcx
	movb	%al, -185(%rbp)                 ## 1-byte Spill
	.loc	1 110 18                        ## vmm/guest/pid1.c:110:18
	jae	LBB6_17
## %bb.14:                              ##   in Loop: Header=BB6_13 Depth=2
	.loc	1 110 22                        ## vmm/guest/pid1.c:110:22
	movq	-104(%rbp), %rax
	movq	%rax, -200(%rbp)                ## 8-byte Spill
	.loc	1 110 21                        ## vmm/guest/pid1.c:110:21
	cmpq	$0, %rax
	jne	LBB6_16
## %bb.15:                              ##   in Loop: Header=BB6_13 Depth=2
	.loc	1 0 21                          ## vmm/guest/pid1.c:0:21
	movq	-200(%rbp), %rsi                ## 8-byte Reload
	.loc	1 110 21                        ## vmm/guest/pid1.c:110:21
	leaq	l___unnamed_31(%rip), %rdi
	callq	___ubsan_handle_type_mismatch_v1
LBB6_16:                                ##   in Loop: Header=BB6_13 Depth=2
	.loc	1 0 21                          ## vmm/guest/pid1.c:0:21
	movq	-200(%rbp), %rax                ## 8-byte Reload
	.loc	1 110 21                        ## vmm/guest/pid1.c:110:21
	movsbl	(%rax), %eax
	.loc	1 110 24                        ## vmm/guest/pid1.c:110:24
	cmpl	$10, %eax
	setne	%al
	movb	%al, -185(%rbp)                 ## 1-byte Spill
LBB6_17:                                ##   in Loop: Header=BB6_13 Depth=2
	.loc	1 0 24                          ## vmm/guest/pid1.c:0:24
	movb	-185(%rbp), %al                 ## 1-byte Reload
	.loc	1 110 3                         ## vmm/guest/pid1.c:110:3
	testb	$1, %al
	jne	LBB6_18
	jmp	LBB6_21
LBB6_18:                                ##   in Loop: Header=BB6_13 Depth=2
	.loc	1 111 5 is_stmt 1               ## vmm/guest/pid1.c:111:5
	movq	-104(%rbp), %rdx
	movq	%rdx, -224(%rbp)                ## 8-byte Spill
	testq	%rdx, %rdx
	setne	%al
	movq	%rdx, %rcx
	incq	%rcx
	movq	%rcx, -216(%rbp)                ## 8-byte Spill
	movq	%rcx, -208(%rbp)                ## 8-byte Spill
	setne	%sil
	xorb	%sil, %al
	xorb	$1, %al
	cmpq	%rdx, %rcx
	setae	%cl
	andb	$-1, %cl
	andb	%cl, %al
	testb	$1, %al
	jne	LBB6_20
## %bb.19:                              ##   in Loop: Header=BB6_13 Depth=2
	.loc	1 0 5 is_stmt 0                 ## vmm/guest/pid1.c:0:5
	movq	-208(%rbp), %rdx                ## 8-byte Reload
	movq	-224(%rbp), %rsi                ## 8-byte Reload
	.loc	1 111 5                         ## vmm/guest/pid1.c:111:5
	leaq	l___unnamed_32(%rip), %rdi
	callq	___ubsan_handle_pointer_overflow
LBB6_20:                                ##   in Loop: Header=BB6_13 Depth=2
	.loc	1 0 5                           ## vmm/guest/pid1.c:0:5
	movq	-216(%rbp), %rax                ## 8-byte Reload
	.loc	1 111 5                         ## vmm/guest/pid1.c:111:5
	movq	%rax, -104(%rbp)
	.loc	1 110 3 is_stmt 1               ## vmm/guest/pid1.c:110:3
	jmp	LBB6_13
LBB6_21:                                ##   in Loop: Header=BB6_11 Depth=1
	.loc	1 112 4                         ## vmm/guest/pid1.c:112:4
	movq	-104(%rbp), %rax
	movq	%rax, -232(%rbp)                ## 8-byte Spill
	.loc	1 112 6 is_stmt 0               ## vmm/guest/pid1.c:112:6
	cmpq	$0, %rax
	jne	LBB6_23
## %bb.22:                              ##   in Loop: Header=BB6_11 Depth=1
	.loc	1 0 6                           ## vmm/guest/pid1.c:0:6
	movq	-232(%rbp), %rsi                ## 8-byte Reload
	.loc	1 112 6                         ## vmm/guest/pid1.c:112:6
	leaq	l___unnamed_33(%rip), %rdi
	callq	___ubsan_handle_type_mismatch_v1
LBB6_23:                                ##   in Loop: Header=BB6_11 Depth=1
	.loc	1 0 6                           ## vmm/guest/pid1.c:0:6
	movq	-232(%rbp), %rax                ## 8-byte Reload
	.loc	1 112 6                         ## vmm/guest/pid1.c:112:6
	movb	$0, (%rax)
Ltmp68:
	.loc	1 113 8 is_stmt 1               ## vmm/guest/pid1.c:113:8
	movq	-120(%rbp), %rax
	movq	%rax, -240(%rbp)                ## 8-byte Spill
	.loc	1 113 7 is_stmt 0               ## vmm/guest/pid1.c:113:7
	cmpq	$0, %rax
	jne	LBB6_25
## %bb.24:                              ##   in Loop: Header=BB6_11 Depth=1
	.loc	1 0 7                           ## vmm/guest/pid1.c:0:7
	movq	-240(%rbp), %rsi                ## 8-byte Reload
	.loc	1 113 7                         ## vmm/guest/pid1.c:113:7
	leaq	l___unnamed_34(%rip), %rdi
	callq	___ubsan_handle_type_mismatch_v1
LBB6_25:                                ##   in Loop: Header=BB6_11 Depth=1
	.loc	1 0 7                           ## vmm/guest/pid1.c:0:7
	movq	-240(%rbp), %rax                ## 8-byte Reload
	.loc	1 113 7                         ## vmm/guest/pid1.c:113:7
	movsbl	(%rax), %eax
	.loc	1 113 13                        ## vmm/guest/pid1.c:113:13
	cmpl	$33, %eax
	jne	LBB6_39
## %bb.26:                              ##   in Loop: Header=BB6_11 Depth=1
Ltmp69:
	.loc	1 114 9 is_stmt 1               ## vmm/guest/pid1.c:114:9
	cmpl	$0, -60(%rbp)
	.loc	1 114 14 is_stmt 0              ## vmm/guest/pid1.c:114:14
	je	LBB6_28
## %bb.27:                              ##   in Loop: Header=BB6_11 Depth=1
	.loc	1 114 17                        ## vmm/guest/pid1.c:114:17
	movl	$33554465, %edi                 ## imm = 0x2000021
	leaq	L_.str.5(%rip), %rsi
	xorl	%eax, %eax
	movl	%eax, %r9d
	movq	%r9, %rdx
	movq	%r9, %rcx
	movq	%r9, %r8
	movq	$0, (%rsp)
	callq	_call
	.loc	1 114 74                        ## vmm/guest/pid1.c:114:74
	cmpq	$0, %rax
	.loc	1 114 14                        ## vmm/guest/pid1.c:114:14
	jl	LBB6_29
LBB6_28:
	.loc	1 115 5 is_stmt 1               ## vmm/guest/pid1.c:115:5
	jmp	LBB6_170
Ltmp70:
LBB6_29:                                ##   in Loop: Header=BB6_11 Depth=1
	.loc	1 116 4                         ## vmm/guest/pid1.c:116:4
	movl	$33554528, %edi                 ## imm = 0x2000060
	xorl	%eax, %eax
	movl	%eax, %r9d
	movl	$20, %ecx
	movq	%r9, %rsi
	movq	%r9, %rdx
	movq	%r9, %r8
	movq	$0, (%rsp)
	callq	_call
Ltmp71:
	.loc	1 117 13                        ## vmm/guest/pid1.c:117:13
	movl	$0, -124(%rbp)
LBB6_30:                                ##   Parent Loop BB6_11 Depth=1
                                        ## =>  This Inner Loop Header: Depth=2
Ltmp72:
	.loc	1 117 25 is_stmt 0              ## vmm/guest/pid1.c:117:25
	xorl	%eax, %eax
                                        ## kill: def $al killed $al killed $eax
	cmpl	$2, -60(%rbp)
	movb	%al, -241(%rbp)                 ## 1-byte Spill
	.loc	1 117 34                        ## vmm/guest/pid1.c:117:34
	jne	LBB6_33
## %bb.31:                              ##   in Loop: Header=BB6_30 Depth=2
	.loc	1 117 39                        ## vmm/guest/pid1.c:117:39
	xorl	%eax, %eax
                                        ## kill: def $al killed $al killed $eax
	cmpl	$80, -124(%rbp)
	movb	%al, -241(%rbp)                 ## 1-byte Spill
	.loc	1 117 44                        ## vmm/guest/pid1.c:117:44
	jge	LBB6_33
## %bb.32:                              ##   in Loop: Header=BB6_30 Depth=2
	.loc	1 117 47                        ## vmm/guest/pid1.c:117:47
	movl	$33554465, %edi                 ## imm = 0x2000021
	leaq	L_.str.6(%rip), %rsi
	xorl	%eax, %eax
	movl	%eax, %r9d
	movq	%r9, %rdx
	movq	%r9, %rcx
	movq	%r9, %r8
	movq	$0, (%rsp)
	callq	_call
	.loc	1 117 93                        ## vmm/guest/pid1.c:117:93
	cmpq	$0, %rax
	setl	%al
	movb	%al, -241(%rbp)                 ## 1-byte Spill
Ltmp73:
LBB6_33:                                ##   in Loop: Header=BB6_30 Depth=2
	.loc	1 0 93                          ## vmm/guest/pid1.c:0:93
	movb	-241(%rbp), %al                 ## 1-byte Reload
	.loc	1 117 4                         ## vmm/guest/pid1.c:117:4
	testb	$1, %al
	jne	LBB6_34
	jmp	LBB6_38
LBB6_34:                                ##   in Loop: Header=BB6_30 Depth=2
Ltmp74:
	.loc	1 118 5 is_stmt 1               ## vmm/guest/pid1.c:118:5
	movl	$25000, %edi                    ## imm = 0x61A8
	callq	_sleep_us
## %bb.35:                              ##   in Loop: Header=BB6_30 Depth=2
	.loc	1 117 99                        ## vmm/guest/pid1.c:117:99
	movl	-124(%rbp), %eax
	movl	%eax, -252(%rbp)                ## 4-byte Spill
	incl	%eax
	movl	%eax, -248(%rbp)                ## 4-byte Spill
	seto	%al
	xorb	$-1, %al
	testb	$1, %al
	jne	LBB6_37
## %bb.36:                              ##   in Loop: Header=BB6_30 Depth=2
	.loc	1 0 99 is_stmt 0                ## vmm/guest/pid1.c:0:99
	movl	-252(%rbp), %eax                ## 4-byte Reload
	.loc	1 117 99                        ## vmm/guest/pid1.c:117:99
	movl	%eax, %eax
	movl	%eax, %esi
	leaq	l___unnamed_35(%rip), %rdi
	movl	$1, %edx
	callq	___ubsan_handle_add_overflow
LBB6_37:                                ##   in Loop: Header=BB6_30 Depth=2
	.loc	1 0 99                          ## vmm/guest/pid1.c:0:99
	movl	-248(%rbp), %eax                ## 4-byte Reload
	.loc	1 117 99                        ## vmm/guest/pid1.c:117:99
	movl	%eax, -124(%rbp)
	.loc	1 117 4                         ## vmm/guest/pid1.c:117:4
	jmp	LBB6_30
Ltmp75:
LBB6_38:                                ##   in Loop: Header=BB6_11 Depth=1
	.loc	1 119 4 is_stmt 1               ## vmm/guest/pid1.c:119:4
	jmp	LBB6_167
Ltmp76:
LBB6_39:                                ##   in Loop: Header=BB6_11 Depth=1
	.loc	1 121 8                         ## vmm/guest/pid1.c:121:8
	movq	-120(%rbp), %rax
	movq	%rax, -264(%rbp)                ## 8-byte Spill
	.loc	1 121 7 is_stmt 0               ## vmm/guest/pid1.c:121:7
	cmpq	$0, %rax
	jne	LBB6_41
## %bb.40:                              ##   in Loop: Header=BB6_11 Depth=1
	.loc	1 0 7                           ## vmm/guest/pid1.c:0:7
	movq	-264(%rbp), %rsi                ## 8-byte Reload
	.loc	1 121 7                         ## vmm/guest/pid1.c:121:7
	leaq	l___unnamed_36(%rip), %rdi
	callq	___ubsan_handle_type_mismatch_v1
LBB6_41:                                ##   in Loop: Header=BB6_11 Depth=1
	.loc	1 0 7                           ## vmm/guest/pid1.c:0:7
	movq	-264(%rbp), %rax                ## 8-byte Reload
	.loc	1 121 7                         ## vmm/guest/pid1.c:121:7
	movsbl	(%rax), %eax
	.loc	1 121 13                        ## vmm/guest/pid1.c:121:13
	cmpl	$63, %eax
	jne	LBB6_52
## %bb.42:                              ##   in Loop: Header=BB6_11 Depth=1
Ltmp77:
	.loc	1 122 8 is_stmt 1               ## vmm/guest/pid1.c:122:8
	cmpl	$0, -56(%rbp)
	.loc	1 122 14 is_stmt 0              ## vmm/guest/pid1.c:122:14
	je	LBB6_51
## %bb.43:                              ##   in Loop: Header=BB6_11 Depth=1
	.loc	1 122 21                        ## vmm/guest/pid1.c:122:21
	movl	-92(%rbp), %eax
	movl	%eax, -272(%rbp)                ## 4-byte Spill
	incl	%eax
	movl	%eax, -268(%rbp)                ## 4-byte Spill
	seto	%al
	xorb	$-1, %al
	testb	$1, %al
	jne	LBB6_45
## %bb.44:                              ##   in Loop: Header=BB6_11 Depth=1
	.loc	1 0 21                          ## vmm/guest/pid1.c:0:21
	movl	-272(%rbp), %eax                ## 4-byte Reload
	.loc	1 122 21                        ## vmm/guest/pid1.c:122:21
	movl	%eax, %eax
	movl	%eax, %esi
	leaq	l___unnamed_37(%rip), %rdi
	movl	$1, %edx
	callq	___ubsan_handle_add_overflow
LBB6_45:                                ##   in Loop: Header=BB6_11 Depth=1
	.loc	1 0 21                          ## vmm/guest/pid1.c:0:21
	movl	-272(%rbp), %ecx                ## 4-byte Reload
	movl	-268(%rbp), %eax                ## 4-byte Reload
	.loc	1 122 21                        ## vmm/guest/pid1.c:122:21
	movl	%eax, -92(%rbp)
	.loc	1 122 26                        ## vmm/guest/pid1.c:122:26
	movl	_helpers(%rip), %edx
	movl	%edx, -276(%rbp)                ## 4-byte Spill
	.loc	1 122 24                        ## vmm/guest/pid1.c:122:24
	cmpl	$0, %edx
	setne	%al
	cmpl	$-2147483648, %ecx              ## imm = 0x80000000
	setne	%cl
	cmpl	$-1, %edx
	setne	%dl
	orb	%dl, %cl
	andb	%cl, %al
	testb	$1, %al
	jne	LBB6_47
## %bb.46:                              ##   in Loop: Header=BB6_11 Depth=1
	.loc	1 0 24                          ## vmm/guest/pid1.c:0:24
	movl	-276(%rbp), %eax                ## 4-byte Reload
	movl	-272(%rbp), %ecx                ## 4-byte Reload
	.loc	1 122 24                        ## vmm/guest/pid1.c:122:24
	movl	%ecx, %ecx
	movl	%ecx, %esi
	movl	%eax, %eax
	movl	%eax, %edx
	leaq	l___unnamed_38(%rip), %rdi
	callq	___ubsan_handle_divrem_overflow
LBB6_47:                                ##   in Loop: Header=BB6_11 Depth=1
	.loc	1 0 24                          ## vmm/guest/pid1.c:0:24
	movl	-276(%rbp), %ecx                ## 4-byte Reload
	movl	-272(%rbp), %eax                ## 4-byte Reload
	.loc	1 122 24                        ## vmm/guest/pid1.c:122:24
	cltd
	idivl	%ecx
	.loc	1 122 34                        ## vmm/guest/pid1.c:122:34
	cmpl	-52(%rbp), %edx
	.loc	1 122 14                        ## vmm/guest/pid1.c:122:14
	jne	LBB6_51
## %bb.48:                              ##   in Loop: Header=BB6_11 Depth=1
	.loc	1 123 5 is_stmt 1               ## vmm/guest/pid1.c:123:5
	movq	-120(%rbp), %rdx
	movq	%rdx, -304(%rbp)                ## 8-byte Spill
	testq	%rdx, %rdx
	setne	%al
	movq	%rdx, %rcx
	incq	%rcx
	movq	%rcx, -296(%rbp)                ## 8-byte Spill
	movq	%rcx, %rsi
	movq	%rsi, -288(%rbp)                ## 8-byte Spill
	setne	%sil
	xorb	%sil, %al
	xorb	$1, %al
	subq	%rdx, %rcx
	setae	%cl
	andb	$-1, %cl
	andb	%cl, %al
	testb	$1, %al
	jne	LBB6_50
## %bb.49:                              ##   in Loop: Header=BB6_11 Depth=1
	.loc	1 0 5 is_stmt 0                 ## vmm/guest/pid1.c:0:5
	movq	-288(%rbp), %rdx                ## 8-byte Reload
	movq	-304(%rbp), %rsi                ## 8-byte Reload
	.loc	1 123 5                         ## vmm/guest/pid1.c:123:5
	leaq	l___unnamed_39(%rip), %rdi
	callq	___ubsan_handle_pointer_overflow
LBB6_50:                                ##   in Loop: Header=BB6_11 Depth=1
	.loc	1 0 5                           ## vmm/guest/pid1.c:0:5
	movq	-296(%rbp), %rsi                ## 8-byte Reload
	.loc	1 123 5                         ## vmm/guest/pid1.c:123:5
	movl	$33554465, %edi                 ## imm = 0x2000021
	xorl	%eax, %eax
	movl	%eax, %r9d
	movq	%r9, %rdx
	movq	%r9, %rcx
	movq	%r9, %r8
	movq	$0, (%rsp)
	callq	_call
Ltmp78:
LBB6_51:                                ##   in Loop: Header=BB6_11 Depth=1
	.loc	1 124 4 is_stmt 1               ## vmm/guest/pid1.c:124:4
	jmp	LBB6_167
Ltmp79:
LBB6_52:                                ##   in Loop: Header=BB6_11 Depth=1
	.loc	1 126 8                         ## vmm/guest/pid1.c:126:8
	movq	-120(%rbp), %rax
	movq	%rax, -312(%rbp)                ## 8-byte Spill
	.loc	1 126 7 is_stmt 0               ## vmm/guest/pid1.c:126:7
	cmpq	$0, %rax
	jne	LBB6_54
## %bb.53:                              ##   in Loop: Header=BB6_11 Depth=1
	.loc	1 0 7                           ## vmm/guest/pid1.c:0:7
	movq	-312(%rbp), %rsi                ## 8-byte Reload
	.loc	1 126 7                         ## vmm/guest/pid1.c:126:7
	leaq	l___unnamed_40(%rip), %rdi
	callq	___ubsan_handle_type_mismatch_v1
LBB6_54:                                ##   in Loop: Header=BB6_11 Depth=1
	.loc	1 0 7                           ## vmm/guest/pid1.c:0:7
	movq	-312(%rbp), %rax                ## 8-byte Reload
	.loc	1 126 7                         ## vmm/guest/pid1.c:126:7
	movsbl	(%rax), %eax
	.loc	1 126 13                        ## vmm/guest/pid1.c:126:13
	cmpl	$47, %eax
	jne	LBB6_58
## %bb.55:                              ##   in Loop: Header=BB6_11 Depth=1
Ltmp80:
	.loc	1 127 13 is_stmt 1              ## vmm/guest/pid1.c:127:13
	cmpq	$0, -80(%rbp)
	jl	LBB6_57
## %bb.56:                              ##   in Loop: Header=BB6_11 Depth=1
	.loc	1 128 5                         ## vmm/guest/pid1.c:128:5
	movq	-80(%rbp), %rsi
	movl	$33554438, %edi                 ## imm = 0x2000006
	xorl	%eax, %eax
	movl	%eax, %r9d
	movq	%r9, %rdx
	movq	%r9, %rcx
	movq	%r9, %r8
	movq	$0, (%rsp)
	callq	_call
Ltmp81:
LBB6_57:                                ##   in Loop: Header=BB6_11 Depth=1
	.loc	1 129 11                        ## vmm/guest/pid1.c:129:11
	movq	-120(%rbp), %rsi
	movl	$33554437, %edi                 ## imm = 0x2000005
	xorl	%eax, %eax
	movl	%eax, %r9d
	movq	%r9, %rdx
	movq	%r9, %rcx
	movq	%r9, %r8
	movq	$0, (%rsp)
	callq	_call
	.loc	1 129 9 is_stmt 0               ## vmm/guest/pid1.c:129:9
	movq	%rax, -80(%rbp)
	.loc	1 130 4 is_stmt 1               ## vmm/guest/pid1.c:130:4
	jmp	LBB6_167
Ltmp82:
LBB6_58:                                ##   in Loop: Header=BB6_11 Depth=1
	.loc	1 132 8                         ## vmm/guest/pid1.c:132:8
	leaq	-32(%rbp), %rdi
	xorl	%esi, %esi
	movl	$16, %edx
	callq	_memset
Ltmp83:
	.loc	1 133 12                        ## vmm/guest/pid1.c:133:12
	movl	$0, -128(%rbp)
LBB6_59:                                ##   Parent Loop BB6_11 Depth=1
                                        ## =>  This Loop Header: Depth=2
                                        ##       Child Loop BB6_61 Depth 3
Ltmp84:
	.loc	1 133 21 is_stmt 0              ## vmm/guest/pid1.c:133:21
	cmpl	$2, -128(%rbp)
Ltmp85:
	.loc	1 133 3                         ## vmm/guest/pid1.c:133:3
	jge	LBB6_98
## %bb.60:                              ##   in Loop: Header=BB6_59 Depth=2
Ltmp86:
	.loc	1 134 4 is_stmt 1               ## vmm/guest/pid1.c:134:4
	jmp	LBB6_61
LBB6_61:                                ##   Parent Loop BB6_11 Depth=1
                                        ##     Parent Loop BB6_59 Depth=2
                                        ## =>    This Inner Loop Header: Depth=3
Ltmp87:
	.loc	1 134 12 is_stmt 0              ## vmm/guest/pid1.c:134:12
	movq	-120(%rbp), %rax
	movq	%rax, -320(%rbp)                ## 8-byte Spill
	.loc	1 134 11                        ## vmm/guest/pid1.c:134:11
	cmpq	$0, %rax
	jne	LBB6_63
## %bb.62:                              ##   in Loop: Header=BB6_61 Depth=3
	.loc	1 0 11                          ## vmm/guest/pid1.c:0:11
	movq	-320(%rbp), %rsi                ## 8-byte Reload
	.loc	1 134 11                        ## vmm/guest/pid1.c:134:11
	leaq	l___unnamed_41(%rip), %rdi
	callq	___ubsan_handle_type_mismatch_v1
LBB6_63:                                ##   in Loop: Header=BB6_61 Depth=3
	.loc	1 0 11                          ## vmm/guest/pid1.c:0:11
	movq	-320(%rbp), %rax                ## 8-byte Reload
	.loc	1 134 11                        ## vmm/guest/pid1.c:134:11
	movsbl	(%rax), %ecx
	.loc	1 134 17                        ## vmm/guest/pid1.c:134:17
	xorl	%eax, %eax
                                        ## kill: def $al killed $al killed $eax
	cmpl	$48, %ecx
	movb	%al, -321(%rbp)                 ## 1-byte Spill
	.loc	1 134 24                        ## vmm/guest/pid1.c:134:24
	jl	LBB6_67
## %bb.64:                              ##   in Loop: Header=BB6_61 Depth=3
	.loc	1 134 28                        ## vmm/guest/pid1.c:134:28
	movq	-120(%rbp), %rax
	movq	%rax, -336(%rbp)                ## 8-byte Spill
	.loc	1 134 27                        ## vmm/guest/pid1.c:134:27
	cmpq	$0, %rax
	jne	LBB6_66
## %bb.65:                              ##   in Loop: Header=BB6_61 Depth=3
	.loc	1 0 27                          ## vmm/guest/pid1.c:0:27
	movq	-336(%rbp), %rsi                ## 8-byte Reload
	.loc	1 134 27                        ## vmm/guest/pid1.c:134:27
	leaq	l___unnamed_42(%rip), %rdi
	callq	___ubsan_handle_type_mismatch_v1
LBB6_66:                                ##   in Loop: Header=BB6_61 Depth=3
	.loc	1 0 27                          ## vmm/guest/pid1.c:0:27
	movq	-336(%rbp), %rax                ## 8-byte Reload
	.loc	1 134 27                        ## vmm/guest/pid1.c:134:27
	movsbl	(%rax), %eax
	.loc	1 134 33                        ## vmm/guest/pid1.c:134:33
	cmpl	$57, %eax
	setle	%al
	movb	%al, -321(%rbp)                 ## 1-byte Spill
Ltmp88:
LBB6_67:                                ##   in Loop: Header=BB6_61 Depth=3
	.loc	1 0 33                          ## vmm/guest/pid1.c:0:33
	movb	-321(%rbp), %al                 ## 1-byte Reload
	.loc	1 134 4                         ## vmm/guest/pid1.c:134:4
	testb	$1, %al
	jne	LBB6_68
	jmp	LBB6_92
LBB6_68:                                ##   in Loop: Header=BB6_61 Depth=3
Ltmp89:
	.loc	1 135 14 is_stmt 1              ## vmm/guest/pid1.c:135:14
	movl	-128(%rbp), %eax
	movl	%eax, -340(%rbp)                ## 4-byte Spill
	.loc	1 135 12 is_stmt 0              ## vmm/guest/pid1.c:135:12
	cltq
	cmpq	$2, %rax
	jb	LBB6_70
## %bb.69:                              ##   in Loop: Header=BB6_61 Depth=3
	.loc	1 0 12                          ## vmm/guest/pid1.c:0:12
	movl	-340(%rbp), %eax                ## 4-byte Reload
	.loc	1 135 12                        ## vmm/guest/pid1.c:135:12
	movl	%eax, %eax
	movl	%eax, %esi
	leaq	l___unnamed_43(%rip), %rdi
	callq	___ubsan_handle_out_of_bounds
LBB6_70:                                ##   in Loop: Header=BB6_61 Depth=3
	.loc	1 0 12                          ## vmm/guest/pid1.c:0:12
	movl	-340(%rbp), %eax                ## 4-byte Reload
	.loc	1 135 12                        ## vmm/guest/pid1.c:135:12
	movslq	%eax, %rdi
	shlq	$3, %rdi
	leaq	-32(%rbp), %rsi
	movq	%rsi, -368(%rbp)                ## 8-byte Spill
	testq	%rsi, %rsi
	setne	%al
	movq	%rsi, %rcx
	addq	%rdi, %rcx
	movq	%rcx, -360(%rbp)                ## 8-byte Spill
	movq	%rcx, %rdx
	movq	%rdx, -352(%rbp)                ## 8-byte Spill
	setne	%dl
	xorb	%dl, %al
	xorb	$1, %al
	movb	$1, %dl
	subq	%rsi, %rcx
	setae	%sil
	setb	%cl
	testq	%rdi, %rdi
	movzbl	%sil, %esi
	movzbl	%cl, %ecx
	cmovnsl	%esi, %ecx
                                        ## kill: def $cl killed $cl killed $ecx
	andb	%dl, %cl
	andb	%cl, %al
	testb	$1, %al
	jne	LBB6_72
## %bb.71:                              ##   in Loop: Header=BB6_61 Depth=3
	.loc	1 0 12                          ## vmm/guest/pid1.c:0:12
	movq	-352(%rbp), %rdx                ## 8-byte Reload
	movq	-368(%rbp), %rsi                ## 8-byte Reload
	.loc	1 135 12                        ## vmm/guest/pid1.c:135:12
	leaq	l___unnamed_44(%rip), %rdi
	callq	___ubsan_handle_pointer_overflow
LBB6_72:                                ##   in Loop: Header=BB6_61 Depth=3
	.loc	1 0 12                          ## vmm/guest/pid1.c:0:12
	movq	-360(%rbp), %rcx                ## 8-byte Reload
	.loc	1 135 12                        ## vmm/guest/pid1.c:135:12
	cmpq	$0, %rcx
	setne	%al
	andq	$7, %rcx
	cmpq	$0, %rcx
	sete	%cl
	andb	%cl, %al
	testb	$1, %al
	jne	LBB6_74
## %bb.73:                              ##   in Loop: Header=BB6_61 Depth=3
	.loc	1 0 12                          ## vmm/guest/pid1.c:0:12
	movq	-360(%rbp), %rsi                ## 8-byte Reload
	.loc	1 135 12                        ## vmm/guest/pid1.c:135:12
	leaq	l___unnamed_45(%rip), %rdi
	callq	___ubsan_handle_type_mismatch_v1
LBB6_74:                                ##   in Loop: Header=BB6_61 Depth=3
	.loc	1 0 12                          ## vmm/guest/pid1.c:0:12
	movq	-360(%rbp), %rax                ## 8-byte Reload
	.loc	1 135 12                        ## vmm/guest/pid1.c:135:12
	movq	(%rax), %rax
	movq	%rax, -384(%rbp)                ## 8-byte Spill
	.loc	1 135 17                        ## vmm/guest/pid1.c:135:17
	movl	$10, %ecx
	imulq	%rcx, %rax
	movq	%rax, -376(%rbp)                ## 8-byte Spill
	seto	%al
	xorb	$-1, %al
	testb	$1, %al
	jne	LBB6_76
## %bb.75:                              ##   in Loop: Header=BB6_61 Depth=3
	.loc	1 0 17                          ## vmm/guest/pid1.c:0:17
	movq	-384(%rbp), %rsi                ## 8-byte Reload
	.loc	1 135 17                        ## vmm/guest/pid1.c:135:17
	leaq	l___unnamed_46(%rip), %rdi
	movl	$10, %edx
	callq	___ubsan_handle_mul_overflow
LBB6_76:                                ##   in Loop: Header=BB6_61 Depth=3
	.loc	1 135 25                        ## vmm/guest/pid1.c:135:25
	movq	-120(%rbp), %rax
	movq	%rax, -392(%rbp)                ## 8-byte Spill
	.loc	1 135 24                        ## vmm/guest/pid1.c:135:24
	cmpq	$0, %rax
	jne	LBB6_78
## %bb.77:                              ##   in Loop: Header=BB6_61 Depth=3
	.loc	1 0 24                          ## vmm/guest/pid1.c:0:24
	movq	-392(%rbp), %rsi                ## 8-byte Reload
	.loc	1 135 24                        ## vmm/guest/pid1.c:135:24
	leaq	l___unnamed_47(%rip), %rdi
	callq	___ubsan_handle_type_mismatch_v1
LBB6_78:                                ##   in Loop: Header=BB6_61 Depth=3
	.loc	1 0 24                          ## vmm/guest/pid1.c:0:24
	movq	-376(%rbp), %rax                ## 8-byte Reload
	movq	-392(%rbp), %rcx                ## 8-byte Reload
	.loc	1 135 24                        ## vmm/guest/pid1.c:135:24
	movsbq	(%rcx), %rcx
	movq	%rcx, -408(%rbp)                ## 8-byte Spill
	.loc	1 135 22                        ## vmm/guest/pid1.c:135:22
	addq	%rcx, %rax
	movq	%rax, -400(%rbp)                ## 8-byte Spill
	seto	%al
	xorb	$-1, %al
	testb	$1, %al
	jne	LBB6_80
## %bb.79:                              ##   in Loop: Header=BB6_61 Depth=3
	.loc	1 0 22                          ## vmm/guest/pid1.c:0:22
	movq	-408(%rbp), %rdx                ## 8-byte Reload
	movq	-376(%rbp), %rsi                ## 8-byte Reload
	.loc	1 135 22                        ## vmm/guest/pid1.c:135:22
	leaq	l___unnamed_48(%rip), %rdi
	callq	___ubsan_handle_add_overflow
LBB6_80:                                ##   in Loop: Header=BB6_61 Depth=3
	.loc	1 0 22                          ## vmm/guest/pid1.c:0:22
	movq	-400(%rbp), %rax                ## 8-byte Reload
	.loc	1 135 30                        ## vmm/guest/pid1.c:135:30
	subq	$48, %rax
	movq	%rax, -416(%rbp)                ## 8-byte Spill
	seto	%al
	xorb	$-1, %al
	testb	$1, %al
	jne	LBB6_82
## %bb.81:                              ##   in Loop: Header=BB6_61 Depth=3
	.loc	1 0 30                          ## vmm/guest/pid1.c:0:30
	movq	-400(%rbp), %rsi                ## 8-byte Reload
	.loc	1 135 30                        ## vmm/guest/pid1.c:135:30
	leaq	l___unnamed_49(%rip), %rdi
	movl	$48, %edx
	callq	___ubsan_handle_sub_overflow
LBB6_82:                                ##   in Loop: Header=BB6_61 Depth=3
	.loc	1 135 7                         ## vmm/guest/pid1.c:135:7
	movl	-128(%rbp), %eax
	movl	%eax, -420(%rbp)                ## 4-byte Spill
	.loc	1 135 10                        ## vmm/guest/pid1.c:135:10
	cltq
	cmpq	$2, %rax
	jb	LBB6_84
## %bb.83:                              ##   in Loop: Header=BB6_61 Depth=3
	.loc	1 0 10                          ## vmm/guest/pid1.c:0:10
	movl	-420(%rbp), %eax                ## 4-byte Reload
	.loc	1 135 10                        ## vmm/guest/pid1.c:135:10
	movl	%eax, %eax
	movl	%eax, %esi
	leaq	l___unnamed_50(%rip), %rdi
	callq	___ubsan_handle_out_of_bounds
LBB6_84:                                ##   in Loop: Header=BB6_61 Depth=3
	.loc	1 0 10                          ## vmm/guest/pid1.c:0:10
	movl	-420(%rbp), %eax                ## 4-byte Reload
	.loc	1 135 10                        ## vmm/guest/pid1.c:135:10
	movslq	%eax, %rdi
	shlq	$3, %rdi
	leaq	-32(%rbp), %rsi
	movq	%rsi, -448(%rbp)                ## 8-byte Spill
	testq	%rsi, %rsi
	setne	%al
	movq	%rsi, %rcx
	addq	%rdi, %rcx
	movq	%rcx, -440(%rbp)                ## 8-byte Spill
	movq	%rcx, %rdx
	movq	%rdx, -432(%rbp)                ## 8-byte Spill
	setne	%dl
	xorb	%dl, %al
	xorb	$1, %al
	movb	$1, %dl
	subq	%rsi, %rcx
	setae	%sil
	setb	%cl
	testq	%rdi, %rdi
	movzbl	%sil, %esi
	movzbl	%cl, %ecx
	cmovnsl	%esi, %ecx
                                        ## kill: def $cl killed $cl killed $ecx
	andb	%dl, %cl
	andb	%cl, %al
	testb	$1, %al
	jne	LBB6_86
## %bb.85:                              ##   in Loop: Header=BB6_61 Depth=3
	.loc	1 0 10                          ## vmm/guest/pid1.c:0:10
	movq	-432(%rbp), %rdx                ## 8-byte Reload
	movq	-448(%rbp), %rsi                ## 8-byte Reload
	.loc	1 135 10                        ## vmm/guest/pid1.c:135:10
	leaq	l___unnamed_51(%rip), %rdi
	callq	___ubsan_handle_pointer_overflow
LBB6_86:                                ##   in Loop: Header=BB6_61 Depth=3
	.loc	1 0 10                          ## vmm/guest/pid1.c:0:10
	movq	-440(%rbp), %rcx                ## 8-byte Reload
	.loc	1 135 10                        ## vmm/guest/pid1.c:135:10
	cmpq	$0, %rcx
	setne	%al
	andq	$7, %rcx
	cmpq	$0, %rcx
	sete	%cl
	andb	%cl, %al
	testb	$1, %al
	jne	LBB6_88
## %bb.87:                              ##   in Loop: Header=BB6_61 Depth=3
	.loc	1 0 10                          ## vmm/guest/pid1.c:0:10
	movq	-440(%rbp), %rsi                ## 8-byte Reload
	.loc	1 135 10                        ## vmm/guest/pid1.c:135:10
	leaq	l___unnamed_52(%rip), %rdi
	callq	___ubsan_handle_type_mismatch_v1
LBB6_88:                                ##   in Loop: Header=BB6_61 Depth=3
	.loc	1 0 10                          ## vmm/guest/pid1.c:0:10
	movq	-440(%rbp), %rax                ## 8-byte Reload
	movq	-416(%rbp), %rcx                ## 8-byte Reload
	.loc	1 135 10                        ## vmm/guest/pid1.c:135:10
	movq	%rcx, (%rax)
## %bb.89:                              ##   in Loop: Header=BB6_61 Depth=3
	.loc	1 134 45 is_stmt 1              ## vmm/guest/pid1.c:134:45
	movq	-120(%rbp), %rdx
	movq	%rdx, -472(%rbp)                ## 8-byte Spill
	testq	%rdx, %rdx
	setne	%al
	movq	%rdx, %rcx
	incq	%rcx
	movq	%rcx, -464(%rbp)                ## 8-byte Spill
	movq	%rcx, -456(%rbp)                ## 8-byte Spill
	setne	%sil
	xorb	%sil, %al
	xorb	$1, %al
	cmpq	%rdx, %rcx
	setae	%cl
	andb	$-1, %cl
	andb	%cl, %al
	testb	$1, %al
	jne	LBB6_91
## %bb.90:                              ##   in Loop: Header=BB6_61 Depth=3
	.loc	1 0 45 is_stmt 0                ## vmm/guest/pid1.c:0:45
	movq	-456(%rbp), %rdx                ## 8-byte Reload
	movq	-472(%rbp), %rsi                ## 8-byte Reload
	.loc	1 134 45                        ## vmm/guest/pid1.c:134:45
	leaq	l___unnamed_53(%rip), %rdi
	callq	___ubsan_handle_pointer_overflow
LBB6_91:                                ##   in Loop: Header=BB6_61 Depth=3
	.loc	1 0 45                          ## vmm/guest/pid1.c:0:45
	movq	-464(%rbp), %rax                ## 8-byte Reload
	.loc	1 134 45                        ## vmm/guest/pid1.c:134:45
	movq	%rax, -120(%rbp)
	.loc	1 134 4                         ## vmm/guest/pid1.c:134:4
	jmp	LBB6_61
Ltmp90:
LBB6_92:                                ##   in Loop: Header=BB6_59 Depth=2
	.loc	1 135 32 is_stmt 1              ## vmm/guest/pid1.c:135:32
	jmp	LBB6_93
Ltmp91:
LBB6_93:                                ##   in Loop: Header=BB6_59 Depth=2
	.loc	1 133 27                        ## vmm/guest/pid1.c:133:27
	movl	-128(%rbp), %eax
	movl	%eax, -480(%rbp)                ## 4-byte Spill
	incl	%eax
	movl	%eax, -476(%rbp)                ## 4-byte Spill
	seto	%al
	xorb	$-1, %al
	testb	$1, %al
	jne	LBB6_95
## %bb.94:                              ##   in Loop: Header=BB6_59 Depth=2
	.loc	1 0 27 is_stmt 0                ## vmm/guest/pid1.c:0:27
	movl	-480(%rbp), %eax                ## 4-byte Reload
	.loc	1 133 27                        ## vmm/guest/pid1.c:133:27
	movl	%eax, %eax
	movl	%eax, %esi
	leaq	l___unnamed_54(%rip), %rdi
	movl	$1, %edx
	callq	___ubsan_handle_add_overflow
LBB6_95:                                ##   in Loop: Header=BB6_59 Depth=2
	.loc	1 0 27                          ## vmm/guest/pid1.c:0:27
	movl	-476(%rbp), %eax                ## 4-byte Reload
	.loc	1 133 27                        ## vmm/guest/pid1.c:133:27
	movl	%eax, -128(%rbp)
	.loc	1 133 35                        ## vmm/guest/pid1.c:133:35
	movq	-120(%rbp), %rdx
	movq	%rdx, -504(%rbp)                ## 8-byte Spill
	testq	%rdx, %rdx
	setne	%al
	movq	%rdx, %rcx
	incq	%rcx
	movq	%rcx, -496(%rbp)                ## 8-byte Spill
	movq	%rcx, -488(%rbp)                ## 8-byte Spill
	setne	%sil
	xorb	%sil, %al
	xorb	$1, %al
	cmpq	%rdx, %rcx
	setae	%cl
	andb	$-1, %cl
	andb	%cl, %al
	testb	$1, %al
	jne	LBB6_97
## %bb.96:                              ##   in Loop: Header=BB6_59 Depth=2
	.loc	1 0 35                          ## vmm/guest/pid1.c:0:35
	movq	-488(%rbp), %rdx                ## 8-byte Reload
	movq	-504(%rbp), %rsi                ## 8-byte Reload
	.loc	1 133 35                        ## vmm/guest/pid1.c:133:35
	leaq	l___unnamed_55(%rip), %rdi
	callq	___ubsan_handle_pointer_overflow
LBB6_97:                                ##   in Loop: Header=BB6_59 Depth=2
	.loc	1 0 35                          ## vmm/guest/pid1.c:0:35
	movq	-496(%rbp), %rax                ## 8-byte Reload
	.loc	1 133 35                        ## vmm/guest/pid1.c:133:35
	movq	%rax, -120(%rbp)
	.loc	1 133 3                         ## vmm/guest/pid1.c:133:3
	jmp	LBB6_59
Ltmp92:
LBB6_98:                                ##   in Loop: Header=BB6_11 Depth=1
	.loc	1 136 26 is_stmt 1              ## vmm/guest/pid1.c:136:26
	leaq	-48(%rbp), %rax
	movq	%rax, -512(%rbp)                ## 8-byte Spill
	.loc	1 136 27 is_stmt 0              ## vmm/guest/pid1.c:136:27
	movb	$1, %al
	testb	$1, %al
	jne	LBB6_100
## %bb.99:                              ##   in Loop: Header=BB6_11 Depth=1
	leaq	l___unnamed_56(%rip), %rdi
	xorl	%eax, %eax
	movl	%eax, %esi
	callq	___ubsan_handle_out_of_bounds
LBB6_100:                               ##   in Loop: Header=BB6_11 Depth=1
	movq	-32(%rbp), %rax
	movq	%rax, -528(%rbp)                ## 8-byte Spill
	.loc	1 136 32                        ## vmm/guest/pid1.c:136:32
	movb	$1, %al
	testb	$1, %al
	movb	%al, -513(%rbp)                 ## 1-byte Spill
	jne	LBB6_101
	jmp	LBB6_102
LBB6_101:                               ##   in Loop: Header=BB6_11 Depth=1
	.loc	1 0 32                          ## vmm/guest/pid1.c:0:32
	movq	-528(%rbp), %rax                ## 8-byte Reload
	.loc	1 136 32                        ## vmm/guest/pid1.c:136:32
	shrq	$53, %rax
	cmpq	$0, %rax
	sete	%al
	movb	%al, -513(%rbp)                 ## 1-byte Spill
LBB6_102:                               ##   in Loop: Header=BB6_11 Depth=1
	.loc	1 0 32                          ## vmm/guest/pid1.c:0:32
	movb	-513(%rbp), %al                 ## 1-byte Reload
	.loc	1 136 32                        ## vmm/guest/pid1.c:136:32
	andb	$1, %al
	testb	$1, %al
	jne	LBB6_104
## %bb.103:                             ##   in Loop: Header=BB6_11 Depth=1
	.loc	1 0 32                          ## vmm/guest/pid1.c:0:32
	movq	-528(%rbp), %rsi                ## 8-byte Reload
	.loc	1 136 32                        ## vmm/guest/pid1.c:136:32
	leaq	l___unnamed_57(%rip), %rdi
	movl	$10, %edx
	callq	___ubsan_handle_shift_out_of_bounds
LBB6_104:                               ##   in Loop: Header=BB6_11 Depth=1
	.loc	1 0 32                          ## vmm/guest/pid1.c:0:32
	movq	-512(%rbp), %rax                ## 8-byte Reload
	movq	-528(%rbp), %rcx                ## 8-byte Reload
	.loc	1 136 32                        ## vmm/guest/pid1.c:136:32
	shlq	$10, %rcx
	.loc	1 136 26                        ## vmm/guest/pid1.c:136:26
	movq	%rcx, (%rax)
	leaq	-48(%rbp), %rax
	addq	$8, %rax
	movq	%rax, -536(%rbp)                ## 8-byte Spill
	.loc	1 136 45                        ## vmm/guest/pid1.c:136:45
	movb	$1, %al
	testb	$1, %al
	jne	LBB6_106
## %bb.105:                             ##   in Loop: Header=BB6_11 Depth=1
	leaq	l___unnamed_58(%rip), %rdi
	movl	$1, %esi
	callq	___ubsan_handle_out_of_bounds
LBB6_106:                               ##   in Loop: Header=BB6_11 Depth=1
	leaq	-24(%rbp), %rcx
	movq	%rcx, -560(%rbp)                ## 8-byte Spill
	leaq	-32(%rbp), %rdx
	movq	%rdx, -552(%rbp)                ## 8-byte Spill
	movq	%rcx, %rax
	movq	%rax, -544(%rbp)                ## 8-byte Spill
	testq	%rdx, %rdx
	setne	%al
	testq	%rcx, %rcx
	setne	%sil
	xorb	%sil, %al
	xorb	$1, %al
	subq	%rdx, %rcx
	setae	%cl
	andb	$-1, %cl
	andb	%cl, %al
	testb	$1, %al
	jne	LBB6_108
## %bb.107:                             ##   in Loop: Header=BB6_11 Depth=1
	.loc	1 0 45                          ## vmm/guest/pid1.c:0:45
	movq	-544(%rbp), %rdx                ## 8-byte Reload
	movq	-552(%rbp), %rsi                ## 8-byte Reload
	.loc	1 136 45                        ## vmm/guest/pid1.c:136:45
	leaq	l___unnamed_59(%rip), %rdi
	callq	___ubsan_handle_pointer_overflow
LBB6_108:                               ##   in Loop: Header=BB6_11 Depth=1
	.loc	1 0 45                          ## vmm/guest/pid1.c:0:45
	movq	-560(%rbp), %rcx                ## 8-byte Reload
	.loc	1 136 45                        ## vmm/guest/pid1.c:136:45
	cmpq	$0, %rcx
	setne	%al
	andq	$7, %rcx
	cmpq	$0, %rcx
	sete	%cl
	andb	%cl, %al
	testb	$1, %al
	jne	LBB6_110
## %bb.109:                             ##   in Loop: Header=BB6_11 Depth=1
	.loc	1 0 45                          ## vmm/guest/pid1.c:0:45
	movq	-560(%rbp), %rsi                ## 8-byte Reload
	.loc	1 136 45                        ## vmm/guest/pid1.c:136:45
	leaq	l___unnamed_60(%rip), %rdi
	callq	___ubsan_handle_type_mismatch_v1
LBB6_110:                               ##   in Loop: Header=BB6_11 Depth=1
	.loc	1 0 45                          ## vmm/guest/pid1.c:0:45
	movq	-560(%rbp), %rax                ## 8-byte Reload
	.loc	1 136 45                        ## vmm/guest/pid1.c:136:45
	movq	(%rax), %rax
	movq	%rax, -576(%rbp)                ## 8-byte Spill
	.loc	1 136 50                        ## vmm/guest/pid1.c:136:50
	movb	$1, %al
	testb	$1, %al
	movb	%al, -561(%rbp)                 ## 1-byte Spill
	jne	LBB6_111
	jmp	LBB6_112
LBB6_111:                               ##   in Loop: Header=BB6_11 Depth=1
	.loc	1 0 50                          ## vmm/guest/pid1.c:0:50
	movq	-576(%rbp), %rax                ## 8-byte Reload
	.loc	1 136 50                        ## vmm/guest/pid1.c:136:50
	shrq	$53, %rax
	cmpq	$0, %rax
	sete	%al
	movb	%al, -561(%rbp)                 ## 1-byte Spill
LBB6_112:                               ##   in Loop: Header=BB6_11 Depth=1
	.loc	1 0 50                          ## vmm/guest/pid1.c:0:50
	movb	-561(%rbp), %al                 ## 1-byte Reload
	.loc	1 136 50                        ## vmm/guest/pid1.c:136:50
	andb	$1, %al
	testb	$1, %al
	jne	LBB6_114
## %bb.113:                             ##   in Loop: Header=BB6_11 Depth=1
	.loc	1 0 50                          ## vmm/guest/pid1.c:0:50
	movq	-576(%rbp), %rsi                ## 8-byte Reload
	.loc	1 136 50                        ## vmm/guest/pid1.c:136:50
	leaq	l___unnamed_61(%rip), %rdi
	movl	$10, %edx
	callq	___ubsan_handle_shift_out_of_bounds
LBB6_114:                               ##   in Loop: Header=BB6_11 Depth=1
	.loc	1 0 50                          ## vmm/guest/pid1.c:0:50
	movq	-536(%rbp), %rax                ## 8-byte Reload
	movq	-576(%rbp), %rcx                ## 8-byte Reload
	.loc	1 136 50                        ## vmm/guest/pid1.c:136:50
	shlq	$10, %rcx
                                        ## kill: def $ecx killed $ecx killed $rcx
	.loc	1 136 26                        ## vmm/guest/pid1.c:136:26
	movl	%ecx, (%rax)
	leaq	-48(%rbp), %rdi
	addq	$12, %rdi
	xorl	%esi, %esi
	movl	$4, %edx
	callq	_memset
Ltmp93:
	.loc	1 137 13 is_stmt 1              ## vmm/guest/pid1.c:137:13
	cmpl	$-1, -52(%rbp)
	.loc	1 137 23 is_stmt 0              ## vmm/guest/pid1.c:137:23
	jne	LBB6_124
## %bb.115:                             ##   in Loop: Header=BB6_11 Depth=1
	.loc	1 137 31                        ## vmm/guest/pid1.c:137:31
	cmpq	$0, -80(%rbp)
	.loc	1 137 36                        ## vmm/guest/pid1.c:137:36
	jl	LBB6_124
## %bb.116:                             ##   in Loop: Header=BB6_11 Depth=1
	.loc	1 137 39                        ## vmm/guest/pid1.c:137:39
	movb	$1, %al
	testb	$1, %al
	jne	LBB6_118
	jmp	LBB6_117
LBB6_117:                               ##   in Loop: Header=BB6_11 Depth=1
	leaq	l___unnamed_62(%rip), %rdi
	movl	$1, %esi
	callq	___ubsan_handle_out_of_bounds
LBB6_118:                               ##   in Loop: Header=BB6_11 Depth=1
	leaq	-24(%rbp), %rcx
	movq	%rcx, -600(%rbp)                ## 8-byte Spill
	leaq	-32(%rbp), %rdx
	movq	%rdx, -592(%rbp)                ## 8-byte Spill
	movq	%rcx, %rax
	movq	%rax, -584(%rbp)                ## 8-byte Spill
	testq	%rdx, %rdx
	setne	%al
	testq	%rcx, %rcx
	setne	%sil
	xorb	%sil, %al
	xorb	$1, %al
	subq	%rdx, %rcx
	setae	%cl
	andb	$-1, %cl
	andb	%cl, %al
	testb	$1, %al
	jne	LBB6_120
## %bb.119:                             ##   in Loop: Header=BB6_11 Depth=1
	.loc	1 0 39                          ## vmm/guest/pid1.c:0:39
	movq	-584(%rbp), %rdx                ## 8-byte Reload
	movq	-592(%rbp), %rsi                ## 8-byte Reload
	.loc	1 137 39                        ## vmm/guest/pid1.c:137:39
	leaq	l___unnamed_63(%rip), %rdi
	callq	___ubsan_handle_pointer_overflow
LBB6_120:                               ##   in Loop: Header=BB6_11 Depth=1
	.loc	1 0 39                          ## vmm/guest/pid1.c:0:39
	movq	-600(%rbp), %rcx                ## 8-byte Reload
	.loc	1 137 39                        ## vmm/guest/pid1.c:137:39
	cmpq	$0, %rcx
	setne	%al
	andq	$7, %rcx
	cmpq	$0, %rcx
	sete	%cl
	andb	%cl, %al
	testb	$1, %al
	jne	LBB6_122
## %bb.121:                             ##   in Loop: Header=BB6_11 Depth=1
	.loc	1 0 39                          ## vmm/guest/pid1.c:0:39
	movq	-600(%rbp), %rsi                ## 8-byte Reload
	.loc	1 137 39                        ## vmm/guest/pid1.c:137:39
	leaq	l___unnamed_64(%rip), %rdi
	callq	___ubsan_handle_type_mismatch_v1
LBB6_122:                               ##   in Loop: Header=BB6_11 Depth=1
	.loc	1 0 39                          ## vmm/guest/pid1.c:0:39
	movq	-600(%rbp), %rax                ## 8-byte Reload
	.loc	1 137 39                        ## vmm/guest/pid1.c:137:39
	cmpq	$0, (%rax)
	.loc	1 137 36                        ## vmm/guest/pid1.c:137:36
	je	LBB6_124
## %bb.123:                             ##   in Loop: Header=BB6_11 Depth=1
	.loc	1 138 4 is_stmt 1               ## vmm/guest/pid1.c:138:4
	movq	-80(%rbp), %rsi
	leaq	-48(%rbp), %rcx
	movl	$33554524, %edi                 ## imm = 0x200005C
	movl	$44, %edx
	xorl	%eax, %eax
	movl	%eax, %r9d
	movq	%r9, %r8
	movq	$0, (%rsp)
	callq	_call
Ltmp94:
LBB6_124:                               ##   in Loop: Header=BB6_11 Depth=1
	.loc	1 139 18                        ## vmm/guest/pid1.c:139:18
	movb	$1, %al
	testb	$1, %al
	jne	LBB6_126
	jmp	LBB6_125
LBB6_125:                               ##   in Loop: Header=BB6_11 Depth=1
	leaq	l___unnamed_65(%rip), %rdi
	xorl	%eax, %eax
	movl	%eax, %esi
	callq	___ubsan_handle_out_of_bounds
LBB6_126:                               ##   in Loop: Header=BB6_11 Depth=1
	movq	-32(%rbp), %rax
	movq	%rax, -616(%rbp)                ## 8-byte Spill
	.loc	1 139 23 is_stmt 0              ## vmm/guest/pid1.c:139:23
	movb	$1, %al
	testb	$1, %al
	movb	%al, -601(%rbp)                 ## 1-byte Spill
	jne	LBB6_127
	jmp	LBB6_128
LBB6_127:                               ##   in Loop: Header=BB6_11 Depth=1
	.loc	1 0 23                          ## vmm/guest/pid1.c:0:23
	movq	-616(%rbp), %rax                ## 8-byte Reload
	.loc	1 139 23                        ## vmm/guest/pid1.c:139:23
	shrq	$53, %rax
	cmpq	$0, %rax
	sete	%al
	movb	%al, -601(%rbp)                 ## 1-byte Spill
LBB6_128:                               ##   in Loop: Header=BB6_11 Depth=1
	.loc	1 0 23                          ## vmm/guest/pid1.c:0:23
	movb	-601(%rbp), %al                 ## 1-byte Reload
	.loc	1 139 23                        ## vmm/guest/pid1.c:139:23
	andb	$1, %al
	testb	$1, %al
	jne	LBB6_130
## %bb.129:                             ##   in Loop: Header=BB6_11 Depth=1
	.loc	1 0 23                          ## vmm/guest/pid1.c:0:23
	movq	-616(%rbp), %rsi                ## 8-byte Reload
	.loc	1 139 23                        ## vmm/guest/pid1.c:139:23
	leaq	l___unnamed_66(%rip), %rdi
	movl	$10, %edx
	callq	___ubsan_handle_shift_out_of_bounds
LBB6_130:                               ##   in Loop: Header=BB6_11 Depth=1
	.loc	1 0 23                          ## vmm/guest/pid1.c:0:23
	movq	-616(%rbp), %rax                ## 8-byte Reload
	.loc	1 139 23                        ## vmm/guest/pid1.c:139:23
	shlq	$10, %rax
	.loc	1 139 13                        ## vmm/guest/pid1.c:139:13
	movq	%rax, -136(%rbp)
	.loc	1 139 38                        ## vmm/guest/pid1.c:139:38
	movb	$1, %al
	testb	$1, %al
	jne	LBB6_132
## %bb.131:                             ##   in Loop: Header=BB6_11 Depth=1
	leaq	l___unnamed_67(%rip), %rdi
	xorl	%eax, %eax
	movl	%eax, %esi
	callq	___ubsan_handle_out_of_bounds
LBB6_132:                               ##   in Loop: Header=BB6_11 Depth=1
	movq	-32(%rbp), %rax
	movq	%rax, -624(%rbp)                ## 8-byte Spill
	.loc	1 139 45                        ## vmm/guest/pid1.c:139:45
	movb	$1, %al
	testb	$1, %al
	jne	LBB6_134
## %bb.133:                             ##   in Loop: Header=BB6_11 Depth=1
	leaq	l___unnamed_68(%rip), %rdi
	movl	$1, %esi
	callq	___ubsan_handle_out_of_bounds
LBB6_134:                               ##   in Loop: Header=BB6_11 Depth=1
	leaq	-24(%rbp), %rcx
	movq	%rcx, -648(%rbp)                ## 8-byte Spill
	leaq	-32(%rbp), %rdx
	movq	%rdx, -640(%rbp)                ## 8-byte Spill
	movq	%rcx, %rax
	movq	%rax, -632(%rbp)                ## 8-byte Spill
	testq	%rdx, %rdx
	setne	%al
	testq	%rcx, %rcx
	setne	%sil
	xorb	%sil, %al
	xorb	$1, %al
	subq	%rdx, %rcx
	setae	%cl
	andb	$-1, %cl
	andb	%cl, %al
	testb	$1, %al
	jne	LBB6_136
## %bb.135:                             ##   in Loop: Header=BB6_11 Depth=1
	.loc	1 0 45                          ## vmm/guest/pid1.c:0:45
	movq	-632(%rbp), %rdx                ## 8-byte Reload
	movq	-640(%rbp), %rsi                ## 8-byte Reload
	.loc	1 139 45                        ## vmm/guest/pid1.c:139:45
	leaq	l___unnamed_69(%rip), %rdi
	callq	___ubsan_handle_pointer_overflow
LBB6_136:                               ##   in Loop: Header=BB6_11 Depth=1
	.loc	1 0 45                          ## vmm/guest/pid1.c:0:45
	movq	-648(%rbp), %rcx                ## 8-byte Reload
	.loc	1 139 45                        ## vmm/guest/pid1.c:139:45
	cmpq	$0, %rcx
	setne	%al
	andq	$7, %rcx
	cmpq	$0, %rcx
	sete	%cl
	andb	%cl, %al
	testb	$1, %al
	jne	LBB6_138
## %bb.137:                             ##   in Loop: Header=BB6_11 Depth=1
	.loc	1 0 45                          ## vmm/guest/pid1.c:0:45
	movq	-648(%rbp), %rsi                ## 8-byte Reload
	.loc	1 139 45                        ## vmm/guest/pid1.c:139:45
	leaq	l___unnamed_70(%rip), %rdi
	callq	___ubsan_handle_type_mismatch_v1
LBB6_138:                               ##   in Loop: Header=BB6_11 Depth=1
	.loc	1 0 45                          ## vmm/guest/pid1.c:0:45
	movq	-624(%rbp), %rax                ## 8-byte Reload
	movq	-648(%rbp), %rcx                ## 8-byte Reload
	.loc	1 139 45                        ## vmm/guest/pid1.c:139:45
	movq	(%rcx), %rcx
	movq	%rcx, -664(%rbp)                ## 8-byte Spill
	.loc	1 139 43                        ## vmm/guest/pid1.c:139:43
	addq	%rcx, %rax
	movq	%rax, -656(%rbp)                ## 8-byte Spill
	seto	%al
	xorb	$-1, %al
	testb	$1, %al
	jne	LBB6_140
## %bb.139:                             ##   in Loop: Header=BB6_11 Depth=1
	.loc	1 0 43                          ## vmm/guest/pid1.c:0:43
	movq	-664(%rbp), %rdx                ## 8-byte Reload
	movq	-624(%rbp), %rsi                ## 8-byte Reload
	.loc	1 139 43                        ## vmm/guest/pid1.c:139:43
	leaq	l___unnamed_71(%rip), %rdi
	callq	___ubsan_handle_add_overflow
LBB6_140:                               ##   in Loop: Header=BB6_11 Depth=1
	.loc	1 139 51                        ## vmm/guest/pid1.c:139:51
	movb	$1, %al
	testb	$1, %al
	movb	%al, -665(%rbp)                 ## 1-byte Spill
	jne	LBB6_141
	jmp	LBB6_142
LBB6_141:                               ##   in Loop: Header=BB6_11 Depth=1
	.loc	1 0 51                          ## vmm/guest/pid1.c:0:51
	movq	-656(%rbp), %rax                ## 8-byte Reload
	.loc	1 139 51                        ## vmm/guest/pid1.c:139:51
	shrq	$53, %rax
	cmpq	$0, %rax
	sete	%al
	movb	%al, -665(%rbp)                 ## 1-byte Spill
LBB6_142:                               ##   in Loop: Header=BB6_11 Depth=1
	.loc	1 0 51                          ## vmm/guest/pid1.c:0:51
	movb	-665(%rbp), %al                 ## 1-byte Reload
	.loc	1 139 51                        ## vmm/guest/pid1.c:139:51
	andb	$1, %al
	testb	$1, %al
	jne	LBB6_144
## %bb.143:                             ##   in Loop: Header=BB6_11 Depth=1
	.loc	1 0 51                          ## vmm/guest/pid1.c:0:51
	movq	-656(%rbp), %rsi                ## 8-byte Reload
	.loc	1 139 51                        ## vmm/guest/pid1.c:139:51
	leaq	l___unnamed_72(%rip), %rdi
	movl	$10, %edx
	callq	___ubsan_handle_shift_out_of_bounds
LBB6_144:                               ##   in Loop: Header=BB6_11 Depth=1
	.loc	1 0 51                          ## vmm/guest/pid1.c:0:51
	movq	-656(%rbp), %rax                ## 8-byte Reload
	.loc	1 139 51                        ## vmm/guest/pid1.c:139:51
	shlq	$10, %rax
	.loc	1 139 30                        ## vmm/guest/pid1.c:139:30
	movq	%rax, -144(%rbp)
LBB6_145:                               ##   Parent Loop BB6_11 Depth=1
                                        ## =>  This Inner Loop Header: Depth=2
Ltmp95:
	.loc	1 139 64                        ## vmm/guest/pid1.c:139:64
	xorl	%eax, %eax
                                        ## kill: def $al killed $al killed $eax
	cmpl	$0, -52(%rbp)
	movb	%al, -666(%rbp)                 ## 1-byte Spill
	.loc	1 139 69                        ## vmm/guest/pid1.c:139:69
	jl	LBB6_148
## %bb.146:                             ##   in Loop: Header=BB6_145 Depth=2
	.loc	1 139 77                        ## vmm/guest/pid1.c:139:77
	xorl	%eax, %eax
                                        ## kill: def $al killed $al killed $eax
	cmpq	$0, -80(%rbp)
	movb	%al, -666(%rbp)                 ## 1-byte Spill
	.loc	1 139 82                        ## vmm/guest/pid1.c:139:82
	jl	LBB6_148
## %bb.147:                             ##   in Loop: Header=BB6_145 Depth=2
	.loc	1 139 85                        ## vmm/guest/pid1.c:139:85
	movq	-136(%rbp), %rax
	.loc	1 139 88                        ## vmm/guest/pid1.c:139:88
	cmpq	-144(%rbp), %rax
	setl	%al
	movb	%al, -666(%rbp)                 ## 1-byte Spill
Ltmp96:
LBB6_148:                               ##   in Loop: Header=BB6_145 Depth=2
	.loc	1 0 88                          ## vmm/guest/pid1.c:0:88
	movb	-666(%rbp), %al                 ## 1-byte Reload
	.loc	1 139 3                         ## vmm/guest/pid1.c:139:3
	testb	$1, %al
	jne	LBB6_149
	jmp	LBB6_166
LBB6_149:                               ##   in Loop: Header=BB6_145 Depth=2
Ltmp97:
	.loc	1 140 12 is_stmt 1              ## vmm/guest/pid1.c:140:12
	movl	-92(%rbp), %eax
	movl	%eax, -676(%rbp)                ## 4-byte Spill
	incl	%eax
	movl	%eax, -672(%rbp)                ## 4-byte Spill
	seto	%al
	xorb	$-1, %al
	testb	$1, %al
	jne	LBB6_151
## %bb.150:                             ##   in Loop: Header=BB6_145 Depth=2
	.loc	1 0 12 is_stmt 0                ## vmm/guest/pid1.c:0:12
	movl	-676(%rbp), %eax                ## 4-byte Reload
	.loc	1 140 12                        ## vmm/guest/pid1.c:140:12
	movl	%eax, %eax
	movl	%eax, %esi
	leaq	l___unnamed_73(%rip), %rdi
	movl	$1, %edx
	callq	___ubsan_handle_add_overflow
LBB6_151:                               ##   in Loop: Header=BB6_145 Depth=2
	.loc	1 0 12                          ## vmm/guest/pid1.c:0:12
	movl	-676(%rbp), %ecx                ## 4-byte Reload
	movl	-672(%rbp), %eax                ## 4-byte Reload
	.loc	1 140 12                        ## vmm/guest/pid1.c:140:12
	movl	%eax, -92(%rbp)
	.loc	1 140 17                        ## vmm/guest/pid1.c:140:17
	movl	_helpers(%rip), %edx
	movl	%edx, -680(%rbp)                ## 4-byte Spill
	.loc	1 140 15                        ## vmm/guest/pid1.c:140:15
	cmpl	$0, %edx
	setne	%al
	cmpl	$-2147483648, %ecx              ## imm = 0x80000000
	setne	%cl
	cmpl	$-1, %edx
	setne	%dl
	orb	%dl, %cl
	andb	%cl, %al
	testb	$1, %al
	jne	LBB6_153
## %bb.152:                             ##   in Loop: Header=BB6_145 Depth=2
	.loc	1 0 15                          ## vmm/guest/pid1.c:0:15
	movl	-680(%rbp), %eax                ## 4-byte Reload
	movl	-676(%rbp), %ecx                ## 4-byte Reload
	.loc	1 140 15                        ## vmm/guest/pid1.c:140:15
	movl	%ecx, %ecx
	movl	%ecx, %esi
	movl	%eax, %eax
	movl	%eax, %edx
	leaq	l___unnamed_74(%rip), %rdi
	callq	___ubsan_handle_divrem_overflow
LBB6_153:                               ##   in Loop: Header=BB6_145 Depth=2
	.loc	1 0 15                          ## vmm/guest/pid1.c:0:15
	movl	-680(%rbp), %ecx                ## 4-byte Reload
	movl	-676(%rbp), %eax                ## 4-byte Reload
	.loc	1 140 15                        ## vmm/guest/pid1.c:140:15
	cltd
	idivl	%ecx
	.loc	1 140 25                        ## vmm/guest/pid1.c:140:25
	cmpl	-52(%rbp), %edx
	jne	LBB6_162
## %bb.154:                             ##   in Loop: Header=BB6_145 Depth=2
	.loc	1 141 5 is_stmt 1               ## vmm/guest/pid1.c:141:5
	movq	-80(%rbp), %rax
	movq	%rax, -712(%rbp)                ## 8-byte Spill
	movq	-144(%rbp), %rax
	movq	%rax, -704(%rbp)                ## 8-byte Spill
	movq	-136(%rbp), %rcx
	movq	%rcx, -696(%rbp)                ## 8-byte Spill
	subq	%rcx, %rax
	movq	%rax, -688(%rbp)                ## 8-byte Spill
	seto	%al
	xorb	$-1, %al
	testb	$1, %al
	jne	LBB6_156
## %bb.155:                             ##   in Loop: Header=BB6_145 Depth=2
	.loc	1 0 5 is_stmt 0                 ## vmm/guest/pid1.c:0:5
	movq	-696(%rbp), %rdx                ## 8-byte Reload
	movq	-704(%rbp), %rsi                ## 8-byte Reload
	.loc	1 141 5                         ## vmm/guest/pid1.c:141:5
	leaq	l___unnamed_75(%rip), %rdi
	callq	___ubsan_handle_sub_overflow
LBB6_156:                               ##   in Loop: Header=BB6_145 Depth=2
	.loc	1 0 5                           ## vmm/guest/pid1.c:0:5
	movq	-688(%rbp), %rax                ## 8-byte Reload
	.loc	1 141 5                         ## vmm/guest/pid1.c:141:5
	cmpq	$65536, %rax                    ## imm = 0x10000
	jge	LBB6_160
## %bb.157:                             ##   in Loop: Header=BB6_145 Depth=2
	movq	-144(%rbp), %rax
	movq	%rax, -736(%rbp)                ## 8-byte Spill
	movq	-136(%rbp), %rcx
	movq	%rcx, -728(%rbp)                ## 8-byte Spill
	subq	%rcx, %rax
	movq	%rax, -720(%rbp)                ## 8-byte Spill
	seto	%al
	xorb	$-1, %al
	testb	$1, %al
	jne	LBB6_159
## %bb.158:                             ##   in Loop: Header=BB6_145 Depth=2
	.loc	1 0 5                           ## vmm/guest/pid1.c:0:5
	movq	-728(%rbp), %rdx                ## 8-byte Reload
	movq	-736(%rbp), %rsi                ## 8-byte Reload
	.loc	1 141 5                         ## vmm/guest/pid1.c:141:5
	leaq	l___unnamed_76(%rip), %rdi
	callq	___ubsan_handle_sub_overflow
LBB6_159:                               ##   in Loop: Header=BB6_145 Depth=2
	.loc	1 0 5                           ## vmm/guest/pid1.c:0:5
	movq	-720(%rbp), %rax                ## 8-byte Reload
	movq	%rax, -744(%rbp)                ## 8-byte Spill
	.loc	1 141 5                         ## vmm/guest/pid1.c:141:5
	jmp	LBB6_161
LBB6_160:                               ##   in Loop: Header=BB6_145 Depth=2
	movl	$65536, %eax                    ## imm = 0x10000
	movq	%rax, -744(%rbp)                ## 8-byte Spill
	jmp	LBB6_161
LBB6_161:                               ##   in Loop: Header=BB6_145 Depth=2
	.loc	1 0 5                           ## vmm/guest/pid1.c:0:5
	movq	-712(%rbp), %rsi                ## 8-byte Reload
	movq	-744(%rbp), %rcx                ## 8-byte Reload
	.loc	1 141 5                         ## vmm/guest/pid1.c:141:5
	movq	-136(%rbp), %r8
	movl	$33554585, %edi                 ## imm = 0x2000099
	leaq	_warm.data(%rip), %rdx
	xorl	%eax, %eax
	movl	%eax, %r9d
	movq	$0, (%rsp)
	callq	_call
LBB6_162:                               ##   in Loop: Header=BB6_145 Depth=2
	.loc	1 140 28 is_stmt 1              ## vmm/guest/pid1.c:140:28
	jmp	LBB6_163
Ltmp98:
LBB6_163:                               ##   in Loop: Header=BB6_145 Depth=2
	.loc	1 139 99                        ## vmm/guest/pid1.c:139:99
	movq	-136(%rbp), %rax
	movq	%rax, -760(%rbp)                ## 8-byte Spill
	addq	$65536, %rax                    ## imm = 0x10000
	movq	%rax, -752(%rbp)                ## 8-byte Spill
	seto	%al
	xorb	$-1, %al
	testb	$1, %al
	jne	LBB6_165
## %bb.164:                             ##   in Loop: Header=BB6_145 Depth=2
	.loc	1 0 99 is_stmt 0                ## vmm/guest/pid1.c:0:99
	movq	-760(%rbp), %rsi                ## 8-byte Reload
	.loc	1 139 99                        ## vmm/guest/pid1.c:139:99
	leaq	l___unnamed_77(%rip), %rdi
	movl	$65536, %edx                    ## imm = 0x10000
	callq	___ubsan_handle_add_overflow
LBB6_165:                               ##   in Loop: Header=BB6_145 Depth=2
	.loc	1 0 99                          ## vmm/guest/pid1.c:0:99
	movq	-752(%rbp), %rax                ## 8-byte Reload
	.loc	1 139 99                        ## vmm/guest/pid1.c:139:99
	movq	%rax, -136(%rbp)
	.loc	1 139 3                         ## vmm/guest/pid1.c:139:3
	jmp	LBB6_145
Ltmp99:
LBB6_166:                               ##   in Loop: Header=BB6_11 Depth=1
	.loc	1 142 2 is_stmt 1               ## vmm/guest/pid1.c:142:2
	jmp	LBB6_167
Ltmp100:
LBB6_167:                               ##   in Loop: Header=BB6_11 Depth=1
	.loc	1 108 64                        ## vmm/guest/pid1.c:108:64
	movq	-104(%rbp), %rdx
	movq	%rdx, -784(%rbp)                ## 8-byte Spill
	testq	%rdx, %rdx
	setne	%al
	movq	%rdx, %rcx
	incq	%rcx
	movq	%rcx, -776(%rbp)                ## 8-byte Spill
	movq	%rcx, -768(%rbp)                ## 8-byte Spill
	setne	%sil
	xorb	%sil, %al
	xorb	$1, %al
	cmpq	%rdx, %rcx
	setae	%cl
	andb	$-1, %cl
	andb	%cl, %al
	testb	$1, %al
	jne	LBB6_169
## %bb.168:                             ##   in Loop: Header=BB6_11 Depth=1
	.loc	1 0 64 is_stmt 0                ## vmm/guest/pid1.c:0:64
	movq	-768(%rbp), %rdx                ## 8-byte Reload
	movq	-784(%rbp), %rsi                ## 8-byte Reload
	.loc	1 108 64                        ## vmm/guest/pid1.c:108:64
	leaq	l___unnamed_78(%rip), %rdi
	callq	___ubsan_handle_pointer_overflow
LBB6_169:                               ##   in Loop: Header=BB6_11 Depth=1
	.loc	1 0 64                          ## vmm/guest/pid1.c:0:64
	movq	-776(%rbp), %rax                ## 8-byte Reload
	.loc	1 108 64                        ## vmm/guest/pid1.c:108:64
	movq	%rax, -104(%rbp)
	.loc	1 108 2                         ## vmm/guest/pid1.c:108:2
	jmp	LBB6_11
Ltmp101:
LBB6_170:
	.loc	1 143 1 is_stmt 1               ## vmm/guest/pid1.c:143:1
	movq	___stack_chk_guard@GOTPCREL(%rip), %rax
	movq	(%rax), %rax
	movq	-8(%rbp), %rcx
	cmpq	%rcx, %rax
	jne	LBB6_172
## %bb.171:
	.loc	1 143 1 epilogue_begin is_stmt 0 ## vmm/guest/pid1.c:143:1
	addq	$800, %rsp                      ## imm = 0x320
	popq	%rbp
	retq
LBB6_172:
	.loc	1 0 0                           ## vmm/guest/pid1.c:0:0
	callq	___stack_chk_fail
Ltmp102:
Lfunc_end6:
	.cfi_endproc
                                        ## -- End function
	.p2align	4                               ## -- Begin function fork_
_fork_:                                 ## @fork_
Lfunc_begin7:
	.loc	1 40 0 is_stmt 1                ## vmm/guest/pid1.c:40:0
	.cfi_startproc
## %bb.0:
	pushq	%rbp
	.cfi_def_cfa_offset 16
	.cfi_offset %rbp, -16
	movq	%rsp, %rbp
	.cfi_def_cfa_register %rbp
	subq	$64, %rsp
Ltmp103:
	.loc	1 41 7 prologue_end             ## vmm/guest/pid1.c:41:7
	movq	$33554434, -8(%rbp)             ## imm = 0x2000002
	.loc	1 41 35 is_stmt 0               ## vmm/guest/pid1.c:41:35
	movq	$0, -16(%rbp)
	.loc	1 43 2 is_stmt 1                ## vmm/guest/pid1.c:43:2
	movq	-8(%rbp), %rax
	movq	-16(%rbp), %rdx
	## InlineAsm Start
	syscall
	setb	%sil
	## InlineAsm End
	movb	%sil, -18(%rbp)                 ## 1-byte Spill
	movq	%rax, %rcx
	movb	-18(%rbp), %al                  ## 1-byte Reload
	movq	%rcx, -8(%rbp)
	movb	%al, -17(%rbp)
	movq	%rdx, -16(%rbp)
	.loc	1 44 9                          ## vmm/guest/pid1.c:44:9
	movzbl	-17(%rbp), %eax
	cmpl	$0, %eax
	je	LBB7_4
## %bb.1:
	.loc	1 44 19 is_stmt 0               ## vmm/guest/pid1.c:44:19
	movq	-8(%rbp), %rcx
	movq	%rcx, -40(%rbp)                 ## 8-byte Spill
	.loc	1 44 18                         ## vmm/guest/pid1.c:44:18
	xorl	%eax, %eax
                                        ## kill: def $rax killed $eax
	subq	%rcx, %rax
	movq	%rax, -32(%rbp)                 ## 8-byte Spill
	seto	%al
	xorb	$-1, %al
	testb	$1, %al
	jne	LBB7_3
## %bb.2:
	.loc	1 0 18                          ## vmm/guest/pid1.c:0:18
	movq	-40(%rbp), %rsi                 ## 8-byte Reload
	.loc	1 44 18                         ## vmm/guest/pid1.c:44:18
	leaq	l___unnamed_79(%rip), %rdi
	callq	___ubsan_handle_negate_overflow
LBB7_3:
	.loc	1 0 18                          ## vmm/guest/pid1.c:0:18
	movq	-32(%rbp), %rax                 ## 8-byte Reload
	movq	%rax, -48(%rbp)                 ## 8-byte Spill
	.loc	1 44 9                          ## vmm/guest/pid1.c:44:9
	jmp	LBB7_8
LBB7_4:
	.loc	1 44 25                         ## vmm/guest/pid1.c:44:25
	cmpq	$0, -16(%rbp)
	je	LBB7_6
## %bb.5:
	xorl	%eax, %eax
                                        ## kill: def $rax killed $eax
	movq	%rax, -56(%rbp)                 ## 8-byte Spill
	jmp	LBB7_7
LBB7_6:
	.loc	1 44 37                         ## vmm/guest/pid1.c:44:37
	movq	-8(%rbp), %rax
	movq	%rax, -56(%rbp)                 ## 8-byte Spill
LBB7_7:
	.loc	1 0 37                          ## vmm/guest/pid1.c:0:37
	movq	-56(%rbp), %rax                 ## 8-byte Reload
	movq	%rax, -48(%rbp)                 ## 8-byte Spill
LBB7_8:
	movq	-48(%rbp), %rax                 ## 8-byte Reload
	.loc	1 44 2 epilogue_begin is_stmt 1 ## vmm/guest/pid1.c:44:2
	addq	$64, %rsp
	popq	%rbp
	retq
Ltmp104:
Lfunc_end7:
	.cfi_endproc
                                        ## -- End function
	.p2align	4                               ## -- Begin function run
_run:                                   ## @run
Lfunc_begin8:
	.loc	1 68 0                          ## vmm/guest/pid1.c:68:0
	.cfi_startproc
## %bb.0:
	pushq	%rbp
	.cfi_def_cfa_offset 16
	.cfi_offset %rbp, -16
	movq	%rsp, %rbp
	.cfi_def_cfa_register %rbp
	subq	$80, %rsp
	movq	___stack_chk_guard@GOTPCREL(%rip), %rax
	movq	(%rax), %rax
	movq	%rax, -8(%rbp)
	movq	%rdi, -64(%rbp)
	movq	%rsi, -72(%rbp)
Ltmp105:
	.loc	1 69 24 prologue_end            ## vmm/guest/pid1.c:69:24
	movq	-64(%rbp), %rax
	.loc	1 69 23 is_stmt 0               ## vmm/guest/pid1.c:69:23
	movq	%rax, -48(%rbp)
	.loc	1 69 30                         ## vmm/guest/pid1.c:69:30
	movq	-72(%rbp), %rax
	.loc	1 69 23                         ## vmm/guest/pid1.c:69:23
	movq	%rax, -40(%rbp)
	.loc	1 69 35                         ## vmm/guest/pid1.c:69:35
	movq	-72(%rbp), %rdx
	xorl	%eax, %eax
                                        ## kill: def $rax killed $eax
	leaq	L_.str.7(%rip), %rcx
	cmpq	$0, %rdx
	cmovneq	%rcx, %rax
	.loc	1 69 23                         ## vmm/guest/pid1.c:69:23
	movq	%rax, -32(%rbp)
	movq	$0, -24(%rbp)
	.loc	1 69 118                        ## vmm/guest/pid1.c:69:118
	leaq	-56(%rbp), %rdi
	xorl	%esi, %esi
	movl	$8, %edx
	callq	_memset
	.loc	1 70 2 is_stmt 1                ## vmm/guest/pid1.c:70:2
	xorl	%eax, %eax
	movl	%eax, %edi
	callq	_handle_all
	.loc	1 71 2                          ## vmm/guest/pid1.c:71:2
	movq	-64(%rbp), %rsi
	leaq	-48(%rbp), %rdx
	leaq	-56(%rbp), %rcx
	movl	$33554491, %edi                 ## imm = 0x200003B
	xorl	%eax, %eax
	movl	%eax, %r9d
	movq	%r9, %r8
	movq	$0, (%rsp)
	callq	_call
	.loc	1 72 1                          ## vmm/guest/pid1.c:72:1
	movq	___stack_chk_guard@GOTPCREL(%rip), %rax
	movq	(%rax), %rax
	movq	-8(%rbp), %rcx
	cmpq	%rcx, %rax
	jne	LBB8_2
## %bb.1:
	.loc	1 72 1 epilogue_begin is_stmt 0 ## vmm/guest/pid1.c:72:1
	addq	$80, %rsp
	popq	%rbp
	retq
LBB8_2:
	.loc	1 0 0                           ## vmm/guest/pid1.c:0:0
	callq	___stack_chk_fail
Ltmp106:
Lfunc_end8:
	.cfi_endproc
                                        ## -- End function
	.p2align	4                               ## -- Begin function sign
_sign:                                  ## @sign
Lfunc_begin9:
	.loc	1 163 0 is_stmt 1               ## vmm/guest/pid1.c:163:0
	.cfi_startproc
## %bb.0:
	pushq	%rbp
	.cfi_def_cfa_offset 16
	.cfi_offset %rbp, -16
	movq	%rsp, %rbp
	.cfi_def_cfa_register %rbp
	subq	$240, %rsp
	movq	___stack_chk_guard@GOTPCREL(%rip), %rax
	movq	(%rax), %rax
	movq	%rax, -8(%rbp)
	movq	%rdi, -152(%rbp)
Ltmp107:
	.loc	1 165 12 prologue_end           ## vmm/guest/pid1.c:165:12
	movq	-152(%rbp), %rsi
	movl	$33554437, %edi                 ## imm = 0x2000005
	xorl	%eax, %eax
	movl	%eax, %r9d
	movq	%r9, %rdx
	movq	%r9, %rcx
	movq	%r9, %r8
	movq	$0, (%rsp)
	callq	_call
	.loc	1 165 7 is_stmt 0               ## vmm/guest/pid1.c:165:7
	movq	%rax, -160(%rbp)
Ltmp108:
	.loc	1 166 9 is_stmt 1               ## vmm/guest/pid1.c:166:9
	cmpq	$0, -160(%rbp)
	.loc	1 166 13 is_stmt 0              ## vmm/guest/pid1.c:166:13
	jl	LBB9_2
## %bb.1:
	.loc	1 166 16                        ## vmm/guest/pid1.c:166:16
	movq	-160(%rbp), %rsi
	leaq	-80(%rbp), %rdx
	movl	$33554585, %edi                 ## imm = 0x2000099
	movl	$64, %ecx
	xorl	%eax, %eax
	movl	%eax, %r9d
	movq	%r9, %r8
	movq	$0, (%rsp)
	callq	_call
	.loc	1 166 63                        ## vmm/guest/pid1.c:166:63
	cmpq	$64, %rax
	.loc	1 166 13                        ## vmm/guest/pid1.c:166:13
	je	LBB9_3
LBB9_2:
	.loc	1 167 3 is_stmt 1               ## vmm/guest/pid1.c:167:3
	movb	$0, -137(%rbp)
	jmp	LBB9_16
Ltmp109:
LBB9_3:
	.loc	1 168 22                        ## vmm/guest/pid1.c:168:22
	movq	$0, -136(%rbp)
	leaq	-136(%rbp), %rax
	addq	$8, %rax
	movq	%rax, -168(%rbp)                ## 8-byte Spill
	.loc	1 168 48 is_stmt 0              ## vmm/guest/pid1.c:168:48
	movb	$1, %al
	testb	$1, %al
	jne	LBB9_5
## %bb.4:
	leaq	l___unnamed_80(%rip), %rdi
	movl	$5, %esi
	callq	___ubsan_handle_out_of_bounds
LBB9_5:
	.loc	1 0 48                          ## vmm/guest/pid1.c:0:48
	leaq	-80(%rbp), %rdx
	movq	%rdx, -192(%rbp)                ## 8-byte Spill
	.loc	1 168 48                        ## vmm/guest/pid1.c:168:48
	testq	%rdx, %rdx
	setne	%al
	movq	%rdx, %rcx
	addq	$40, %rcx
	movq	%rcx, -184(%rbp)                ## 8-byte Spill
	movq	%rcx, %rsi
	movq	%rsi, -176(%rbp)                ## 8-byte Spill
	setne	%sil
	xorb	%sil, %al
	xorb	$1, %al
	subq	%rdx, %rcx
	setae	%cl
	andb	$-1, %cl
	andb	%cl, %al
	testb	$1, %al
	jne	LBB9_7
## %bb.6:
	.loc	1 0 48                          ## vmm/guest/pid1.c:0:48
	movq	-176(%rbp), %rdx                ## 8-byte Reload
	movq	-192(%rbp), %rsi                ## 8-byte Reload
	.loc	1 168 48                        ## vmm/guest/pid1.c:168:48
	leaq	l___unnamed_81(%rip), %rdi
	callq	___ubsan_handle_pointer_overflow
LBB9_7:
	.loc	1 0 48                          ## vmm/guest/pid1.c:0:48
	movq	-184(%rbp), %rcx                ## 8-byte Reload
	.loc	1 168 48                        ## vmm/guest/pid1.c:168:48
	cmpq	$0, %rcx
	setne	%al
	andq	$7, %rcx
	cmpq	$0, %rcx
	sete	%cl
	andb	%cl, %al
	testb	$1, %al
	jne	LBB9_9
## %bb.8:
	.loc	1 0 48                          ## vmm/guest/pid1.c:0:48
	movq	-184(%rbp), %rsi                ## 8-byte Reload
	.loc	1 168 48                        ## vmm/guest/pid1.c:168:48
	leaq	l___unnamed_82(%rip), %rdi
	callq	___ubsan_handle_type_mismatch_v1
LBB9_9:
	.loc	1 0 48                          ## vmm/guest/pid1.c:0:48
	movq	-168(%rbp), %rax                ## 8-byte Reload
	movq	-184(%rbp), %rcx                ## 8-byte Reload
	.loc	1 168 48                        ## vmm/guest/pid1.c:168:48
	movq	(%rcx), %rcx
	.loc	1 168 22                        ## vmm/guest/pid1.c:168:22
	movq	%rcx, (%rax)
	leaq	-136(%rbp), %rax
	addq	$16, %rax
	movq	%rax, -200(%rbp)                ## 8-byte Spill
	.loc	1 168 73                        ## vmm/guest/pid1.c:168:73
	movb	$1, %al
	testb	$1, %al
	jne	LBB9_11
## %bb.10:
	leaq	l___unnamed_83(%rip), %rdi
	movl	$6, %esi
	callq	___ubsan_handle_out_of_bounds
LBB9_11:
	.loc	1 0 73                          ## vmm/guest/pid1.c:0:73
	leaq	-80(%rbp), %rdx
	movq	%rdx, -224(%rbp)                ## 8-byte Spill
	.loc	1 168 73                        ## vmm/guest/pid1.c:168:73
	testq	%rdx, %rdx
	setne	%al
	movq	%rdx, %rcx
	addq	$48, %rcx
	movq	%rcx, -216(%rbp)                ## 8-byte Spill
	movq	%rcx, %rsi
	movq	%rsi, -208(%rbp)                ## 8-byte Spill
	setne	%sil
	xorb	%sil, %al
	xorb	$1, %al
	subq	%rdx, %rcx
	setae	%cl
	andb	$-1, %cl
	andb	%cl, %al
	testb	$1, %al
	jne	LBB9_13
## %bb.12:
	.loc	1 0 73                          ## vmm/guest/pid1.c:0:73
	movq	-208(%rbp), %rdx                ## 8-byte Reload
	movq	-224(%rbp), %rsi                ## 8-byte Reload
	.loc	1 168 73                        ## vmm/guest/pid1.c:168:73
	leaq	l___unnamed_84(%rip), %rdi
	callq	___ubsan_handle_pointer_overflow
LBB9_13:
	.loc	1 0 73                          ## vmm/guest/pid1.c:0:73
	movq	-216(%rbp), %rcx                ## 8-byte Reload
	.loc	1 168 73                        ## vmm/guest/pid1.c:168:73
	cmpq	$0, %rcx
	setne	%al
	andq	$15, %rcx
	cmpq	$0, %rcx
	sete	%cl
	andb	%cl, %al
	testb	$1, %al
	jne	LBB9_15
## %bb.14:
	.loc	1 0 73                          ## vmm/guest/pid1.c:0:73
	movq	-216(%rbp), %rsi                ## 8-byte Reload
	.loc	1 168 73                        ## vmm/guest/pid1.c:168:73
	leaq	l___unnamed_85(%rip), %rdi
	callq	___ubsan_handle_type_mismatch_v1
LBB9_15:
	.loc	1 0 73                          ## vmm/guest/pid1.c:0:73
	movq	-200(%rbp), %rax                ## 8-byte Reload
	movq	-216(%rbp), %rcx                ## 8-byte Reload
	.loc	1 168 73                        ## vmm/guest/pid1.c:168:73
	movq	(%rcx), %rcx
	.loc	1 168 22                        ## vmm/guest/pid1.c:168:22
	movq	%rcx, (%rax)
	movq	$0, -112(%rbp)
	leaq	-136(%rbp), %rdi
	addq	$32, %rdi
	xorl	%esi, %esi
	movl	$20, %edx
	callq	_memset
	movl	$0, -84(%rbp)
	.loc	1 169 2 is_stmt 1               ## vmm/guest/pid1.c:169:2
	movq	-160(%rbp), %rsi
	leaq	-136(%rbp), %rcx
	movl	$33554524, %edi                 ## imm = 0x200005C
	movl	$97, %edx
	xorl	%eax, %eax
	movl	%eax, %r9d
	movq	%r9, %r8
	movq	$0, (%rsp)
	callq	_call
	.loc	1 170 2                         ## vmm/guest/pid1.c:170:2
	movq	-160(%rbp), %rsi
	movl	$33554438, %edi                 ## imm = 0x2000006
	xorl	%eax, %eax
	movl	%eax, %r9d
	movq	%r9, %rdx
	movq	%r9, %rcx
	movq	%r9, %r8
	movq	$0, (%rsp)
	callq	_call
	.loc	1 171 2                         ## vmm/guest/pid1.c:171:2
	movb	$1, -137(%rbp)
LBB9_16:
	.loc	1 172 1                         ## vmm/guest/pid1.c:172:1
	movb	-137(%rbp), %al
	movb	%al, -225(%rbp)                 ## 1-byte Spill
	movq	___stack_chk_guard@GOTPCREL(%rip), %rax
	movq	(%rax), %rax
	movq	-8(%rbp), %rcx
	cmpq	%rcx, %rax
	jne	LBB9_18
## %bb.17:
	.loc	1 0 1 is_stmt 0                 ## vmm/guest/pid1.c:0:1
	movb	-225(%rbp), %al                 ## 1-byte Reload
	.loc	1 172 1                         ## vmm/guest/pid1.c:172:1
	andb	$1, %al
	.loc	1 172 1 epilogue_begin          ## vmm/guest/pid1.c:172:1
	addq	$240, %rsp
	popq	%rbp
	retq
LBB9_18:
	.loc	1 0 0                           ## vmm/guest/pid1.c:0:0
	callq	___stack_chk_fail
Ltmp110:
Lfunc_end9:
	.cfi_endproc
                                        ## -- End function
	.p2align	4                               ## -- Begin function cache
_cache:                                 ## @cache
Lfunc_begin10:
	.loc	1 147 0 is_stmt 1               ## vmm/guest/pid1.c:147:0
	.cfi_startproc
## %bb.0:
	pushq	%rbp
	.cfi_def_cfa_offset 16
	.cfi_offset %rbp, -16
	movq	%rsp, %rbp
	.cfi_def_cfa_register %rbp
	subq	$208, %rsp
	movl	%edi, -4(%rbp)
Ltmp111:
	.loc	1 149 19 prologue_end           ## vmm/guest/pid1.c:149:19
	movb	$1, %al
	testb	$1, %al
	jne	LBB10_2
## %bb.1:
	leaq	l___unnamed_86(%rip), %rdi
	movl	$46, %esi
	callq	___ubsan_handle_out_of_bounds
LBB10_2:
	leaq	_cache.path(%rip), %rax
	subq	$-46, %rax
	jne	LBB10_4
	jmp	LBB10_3
LBB10_3:
	leaq	l___unnamed_87(%rip), %rdi
	leaq	_cache.path(%rip), %rsi
	movq	%rsi, %rax
	addq	$46, %rax
	subq	%rsi, %rax
	movq	%rsi, %rdx
	addq	%rax, %rdx
	callq	___ubsan_handle_pointer_overflow
LBB10_4:
	.loc	1 149 34 is_stmt 0              ## vmm/guest/pid1.c:149:34
	leaq	_cache.path(%rip), %rax
	subq	$-45, %rax
	jne	LBB10_6
	jmp	LBB10_5
LBB10_5:
	leaq	l___unnamed_88(%rip), %rdi
	leaq	_cache.path(%rip), %rsi
	addq	$46, %rsi
	movq	%rsi, %rax
	addq	$-1, %rax
	subq	%rsi, %rax
	movq	%rsi, %rdx
	addq	%rax, %rdx
	callq	___ubsan_handle_pointer_overflow
LBB10_6:
	.loc	1 149 8                         ## vmm/guest/pid1.c:149:8
	leaq	_cache.path(%rip), %rax
	addq	$46, %rax
	addq	$-1, %rax
	movq	%rax, -16(%rbp)
	.loc	1 150 3 is_stmt 1               ## vmm/guest/pid1.c:150:3
	movq	-16(%rbp), %rax
	movq	%rax, -24(%rbp)                 ## 8-byte Spill
	.loc	1 150 7 is_stmt 0               ## vmm/guest/pid1.c:150:7
	cmpq	$0, %rax
	jne	LBB10_8
## %bb.7:
	.loc	1 0 7                           ## vmm/guest/pid1.c:0:7
	movq	-24(%rbp), %rsi                 ## 8-byte Reload
	.loc	1 150 7                         ## vmm/guest/pid1.c:150:7
	leaq	l___unnamed_89(%rip), %rdi
	callq	___ubsan_handle_type_mismatch_v1
LBB10_8:
	.loc	1 0 7                           ## vmm/guest/pid1.c:0:7
	movq	-24(%rbp), %rax                 ## 8-byte Reload
	.loc	1 150 7                         ## vmm/guest/pid1.c:150:7
	movb	$104, (%rax)
	.loc	1 150 14                        ## vmm/guest/pid1.c:150:14
	movq	-16(%rbp), %rdx
	movq	%rdx, -48(%rbp)                 ## 8-byte Spill
	.loc	1 150 21                        ## vmm/guest/pid1.c:150:21
	testq	%rdx, %rdx
	setne	%al
	movq	%rdx, %rcx
	incq	%rcx
	movq	%rcx, -40(%rbp)                 ## 8-byte Spill
	movq	%rcx, %rsi
	movq	%rsi, -32(%rbp)                 ## 8-byte Spill
	setne	%sil
	xorb	%sil, %al
	xorb	$1, %al
	subq	%rdx, %rcx
	setae	%cl
	andb	$-1, %cl
	andb	%cl, %al
	testb	$1, %al
	jne	LBB10_10
## %bb.9:
	.loc	1 0 21                          ## vmm/guest/pid1.c:0:21
	movq	-32(%rbp), %rdx                 ## 8-byte Reload
	movq	-48(%rbp), %rsi                 ## 8-byte Reload
	.loc	1 150 21                        ## vmm/guest/pid1.c:150:21
	leaq	l___unnamed_90(%rip), %rdi
	callq	___ubsan_handle_pointer_overflow
LBB10_10:
	.loc	1 0 21                          ## vmm/guest/pid1.c:0:21
	movq	-40(%rbp), %rax                 ## 8-byte Reload
	.loc	1 150 21                        ## vmm/guest/pid1.c:150:21
	cmpq	$0, %rax
	jne	LBB10_12
## %bb.11:
	.loc	1 0 21                          ## vmm/guest/pid1.c:0:21
	movq	-40(%rbp), %rsi                 ## 8-byte Reload
	.loc	1 150 21                        ## vmm/guest/pid1.c:150:21
	leaq	l___unnamed_91(%rip), %rdi
	callq	___ubsan_handle_type_mismatch_v1
LBB10_12:
	.loc	1 0 21                          ## vmm/guest/pid1.c:0:21
	movq	-40(%rbp), %rax                 ## 8-byte Reload
	.loc	1 150 21                        ## vmm/guest/pid1.c:150:21
	movb	$0, (%rax)
Ltmp112:
	.loc	1 151 6 is_stmt 1               ## vmm/guest/pid1.c:151:6
	movl	$33554465, %edi                 ## imm = 0x2000021
	leaq	_cache.path(%rip), %rsi
	xorl	%eax, %eax
	movl	%eax, %r9d
	movq	%r9, %rdx
	movq	%r9, %rcx
	movq	%r9, %r8
	movq	$0, (%rsp)
	callq	_call
	.loc	1 151 43 is_stmt 0              ## vmm/guest/pid1.c:151:43
	cmpq	$0, %rax
	jl	LBB10_16
## %bb.13:
	.loc	1 152 6 is_stmt 1               ## vmm/guest/pid1.c:152:6
	movq	-16(%rbp), %rdx
	movq	%rdx, -72(%rbp)                 ## 8-byte Spill
	testq	%rdx, %rdx
	setne	%al
	movq	%rdx, %rcx
	incq	%rcx
	movq	%rcx, -64(%rbp)                 ## 8-byte Spill
	movq	%rcx, -56(%rbp)                 ## 8-byte Spill
	setne	%sil
	xorb	%sil, %al
	xorb	$1, %al
	cmpq	%rdx, %rcx
	setae	%cl
	andb	$-1, %cl
	andb	%cl, %al
	testb	$1, %al
	jne	LBB10_15
## %bb.14:
	.loc	1 0 6 is_stmt 0                 ## vmm/guest/pid1.c:0:6
	movq	-56(%rbp), %rdx                 ## 8-byte Reload
	movq	-72(%rbp), %rsi                 ## 8-byte Reload
	.loc	1 152 6                         ## vmm/guest/pid1.c:152:6
	leaq	l___unnamed_92(%rip), %rdi
	callq	___ubsan_handle_pointer_overflow
LBB10_15:
	.loc	1 0 6                           ## vmm/guest/pid1.c:0:6
	movq	-64(%rbp), %rax                 ## 8-byte Reload
	.loc	1 152 6                         ## vmm/guest/pid1.c:152:6
	movq	%rax, -16(%rbp)
Ltmp113:
LBB10_16:
	.loc	1 153 11 is_stmt 1              ## vmm/guest/pid1.c:153:11
	movl	-4(%rbp), %edx
	xorl	%eax, %eax
	movl	$46, %ecx
	cmpl	$0, %edx
	cmovnel	%ecx, %eax
                                        ## kill: def $al killed $al killed $eax
	movb	%al, -81(%rbp)                  ## 1-byte Spill
	.loc	1 153 2 is_stmt 0               ## vmm/guest/pid1.c:153:2
	movq	-16(%rbp), %rax
	movq	%rax, -80(%rbp)                 ## 8-byte Spill
	.loc	1 153 9                         ## vmm/guest/pid1.c:153:9
	cmpq	$0, %rax
	jne	LBB10_18
## %bb.17:
	.loc	1 0 9                           ## vmm/guest/pid1.c:0:9
	movq	-80(%rbp), %rsi                 ## 8-byte Reload
	.loc	1 153 9                         ## vmm/guest/pid1.c:153:9
	leaq	l___unnamed_93(%rip), %rdi
	callq	___ubsan_handle_type_mismatch_v1
LBB10_18:
	.loc	1 0 9                           ## vmm/guest/pid1.c:0:9
	movq	-80(%rbp), %rax                 ## 8-byte Reload
	movb	-81(%rbp), %cl                  ## 1-byte Reload
	.loc	1 153 9                         ## vmm/guest/pid1.c:153:9
	movb	%cl, (%rax)
	.loc	1 154 24 is_stmt 1              ## vmm/guest/pid1.c:154:24
	movl	-4(%rbp), %eax
	movl	%eax, -88(%rbp)                 ## 4-byte Spill
	.loc	1 154 26 is_stmt 0              ## vmm/guest/pid1.c:154:26
	cmpl	$-2147483648, %eax              ## imm = 0x80000000
	setne	%al
	orb	$-1, %al
	andb	$1, %al
	testb	$1, %al
	jne	LBB10_20
## %bb.19:
	.loc	1 0 26                          ## vmm/guest/pid1.c:0:26
	movl	-88(%rbp), %eax                 ## 4-byte Reload
	.loc	1 154 26                        ## vmm/guest/pid1.c:154:26
	movl	%eax, %eax
	movl	%eax, %esi
	leaq	l___unnamed_94(%rip), %rdi
	movl	$10, %edx
	callq	___ubsan_handle_divrem_overflow
LBB10_20:
	.loc	1 0 26                          ## vmm/guest/pid1.c:0:26
	movl	-88(%rbp), %eax                 ## 4-byte Reload
	.loc	1 154 26                        ## vmm/guest/pid1.c:154:26
	movl	$10, %ecx
	cltd
	idivl	%ecx
	movl	%eax, -96(%rbp)                 ## 4-byte Spill
	.loc	1 154 22                        ## vmm/guest/pid1.c:154:22
	addl	$48, %eax
	movl	%eax, -92(%rbp)                 ## 4-byte Spill
	seto	%al
	xorb	$-1, %al
	testb	$1, %al
	jne	LBB10_22
## %bb.21:
	.loc	1 0 22                          ## vmm/guest/pid1.c:0:22
	movl	-96(%rbp), %eax                 ## 4-byte Reload
	.loc	1 154 22                        ## vmm/guest/pid1.c:154:22
	movl	%eax, %eax
	movl	%eax, %edx
	leaq	l___unnamed_95(%rip), %rdi
	movl	$48, %esi
	callq	___ubsan_handle_add_overflow
LBB10_22:
	.loc	1 0 22                          ## vmm/guest/pid1.c:0:22
	movl	-92(%rbp), %eax                 ## 4-byte Reload
	movb	%al, -121(%rbp)                 ## 1-byte Spill
	.loc	1 154 2                         ## vmm/guest/pid1.c:154:2
	movq	-16(%rbp), %rdx
	movq	%rdx, -120(%rbp)                ## 8-byte Spill
	.loc	1 154 9                         ## vmm/guest/pid1.c:154:9
	testq	%rdx, %rdx
	setne	%al
	movq	%rdx, %rcx
	incq	%rcx
	movq	%rcx, -112(%rbp)                ## 8-byte Spill
	movq	%rcx, %rsi
	movq	%rsi, -104(%rbp)                ## 8-byte Spill
	setne	%sil
	xorb	%sil, %al
	xorb	$1, %al
	subq	%rdx, %rcx
	setae	%cl
	andb	$-1, %cl
	andb	%cl, %al
	testb	$1, %al
	jne	LBB10_24
## %bb.23:
	.loc	1 0 9                           ## vmm/guest/pid1.c:0:9
	movq	-104(%rbp), %rdx                ## 8-byte Reload
	movq	-120(%rbp), %rsi                ## 8-byte Reload
	.loc	1 154 9                         ## vmm/guest/pid1.c:154:9
	leaq	l___unnamed_96(%rip), %rdi
	callq	___ubsan_handle_pointer_overflow
LBB10_24:
	.loc	1 0 9                           ## vmm/guest/pid1.c:0:9
	movq	-112(%rbp), %rax                ## 8-byte Reload
	.loc	1 154 9                         ## vmm/guest/pid1.c:154:9
	cmpq	$0, %rax
	jne	LBB10_26
## %bb.25:
	.loc	1 0 9                           ## vmm/guest/pid1.c:0:9
	movq	-112(%rbp), %rsi                ## 8-byte Reload
	.loc	1 154 9                         ## vmm/guest/pid1.c:154:9
	leaq	l___unnamed_97(%rip), %rdi
	callq	___ubsan_handle_type_mismatch_v1
LBB10_26:
	.loc	1 0 9                           ## vmm/guest/pid1.c:0:9
	movq	-112(%rbp), %rax                ## 8-byte Reload
	movb	-121(%rbp), %cl                 ## 1-byte Reload
	.loc	1 154 9                         ## vmm/guest/pid1.c:154:9
	movb	%cl, (%rax)
	.loc	1 155 24 is_stmt 1              ## vmm/guest/pid1.c:155:24
	movl	-4(%rbp), %eax
	movl	%eax, -128(%rbp)                ## 4-byte Spill
	.loc	1 155 26 is_stmt 0              ## vmm/guest/pid1.c:155:26
	cmpl	$-2147483648, %eax              ## imm = 0x80000000
	setne	%al
	orb	$-1, %al
	andb	$1, %al
	testb	$1, %al
	jne	LBB10_28
## %bb.27:
	.loc	1 0 26                          ## vmm/guest/pid1.c:0:26
	movl	-128(%rbp), %eax                ## 4-byte Reload
	.loc	1 155 26                        ## vmm/guest/pid1.c:155:26
	movl	%eax, %eax
	movl	%eax, %esi
	leaq	l___unnamed_98(%rip), %rdi
	movl	$10, %edx
	callq	___ubsan_handle_divrem_overflow
LBB10_28:
	.loc	1 0 26                          ## vmm/guest/pid1.c:0:26
	movl	-128(%rbp), %eax                ## 4-byte Reload
	.loc	1 155 26                        ## vmm/guest/pid1.c:155:26
	movl	$10, %ecx
	cltd
	idivl	%ecx
	movl	%edx, -136(%rbp)                ## 4-byte Spill
	.loc	1 155 22                        ## vmm/guest/pid1.c:155:22
	addl	$48, %edx
	movl	%edx, -132(%rbp)                ## 4-byte Spill
	seto	%al
	xorb	$-1, %al
	testb	$1, %al
	jne	LBB10_30
## %bb.29:
	.loc	1 0 22                          ## vmm/guest/pid1.c:0:22
	movl	-136(%rbp), %eax                ## 4-byte Reload
	.loc	1 155 22                        ## vmm/guest/pid1.c:155:22
	movl	%eax, %eax
	movl	%eax, %edx
	leaq	l___unnamed_99(%rip), %rdi
	movl	$48, %esi
	callq	___ubsan_handle_add_overflow
LBB10_30:
	.loc	1 0 22                          ## vmm/guest/pid1.c:0:22
	movl	-132(%rbp), %eax                ## 4-byte Reload
	movb	%al, -161(%rbp)                 ## 1-byte Spill
	.loc	1 155 2                         ## vmm/guest/pid1.c:155:2
	movq	-16(%rbp), %rdx
	movq	%rdx, -160(%rbp)                ## 8-byte Spill
	.loc	1 155 9                         ## vmm/guest/pid1.c:155:9
	testq	%rdx, %rdx
	setne	%al
	movq	%rdx, %rcx
	addq	$2, %rcx
	movq	%rcx, -152(%rbp)                ## 8-byte Spill
	movq	%rcx, %rsi
	movq	%rsi, -144(%rbp)                ## 8-byte Spill
	setne	%sil
	xorb	%sil, %al
	xorb	$1, %al
	subq	%rdx, %rcx
	setae	%cl
	andb	$-1, %cl
	andb	%cl, %al
	testb	$1, %al
	jne	LBB10_32
## %bb.31:
	.loc	1 0 9                           ## vmm/guest/pid1.c:0:9
	movq	-144(%rbp), %rdx                ## 8-byte Reload
	movq	-160(%rbp), %rsi                ## 8-byte Reload
	.loc	1 155 9                         ## vmm/guest/pid1.c:155:9
	leaq	l___unnamed_100(%rip), %rdi
	callq	___ubsan_handle_pointer_overflow
LBB10_32:
	.loc	1 0 9                           ## vmm/guest/pid1.c:0:9
	movq	-152(%rbp), %rax                ## 8-byte Reload
	.loc	1 155 9                         ## vmm/guest/pid1.c:155:9
	cmpq	$0, %rax
	jne	LBB10_34
## %bb.33:
	.loc	1 0 9                           ## vmm/guest/pid1.c:0:9
	movq	-152(%rbp), %rsi                ## 8-byte Reload
	.loc	1 155 9                         ## vmm/guest/pid1.c:155:9
	leaq	l___unnamed_101(%rip), %rdi
	callq	___ubsan_handle_type_mismatch_v1
LBB10_34:
	.loc	1 0 9                           ## vmm/guest/pid1.c:0:9
	movq	-152(%rbp), %rax                ## 8-byte Reload
	movb	-161(%rbp), %cl                 ## 1-byte Reload
	.loc	1 155 9                         ## vmm/guest/pid1.c:155:9
	movb	%cl, (%rax)
	.loc	1 156 2 is_stmt 1               ## vmm/guest/pid1.c:156:2
	movq	-16(%rbp), %rdx
	movq	%rdx, -192(%rbp)                ## 8-byte Spill
	.loc	1 156 9 is_stmt 0               ## vmm/guest/pid1.c:156:9
	testq	%rdx, %rdx
	setne	%al
	movq	%rdx, %rcx
	addq	$3, %rcx
	movq	%rcx, -184(%rbp)                ## 8-byte Spill
	movq	%rcx, %rsi
	movq	%rsi, -176(%rbp)                ## 8-byte Spill
	setne	%sil
	xorb	%sil, %al
	xorb	$1, %al
	subq	%rdx, %rcx
	setae	%cl
	andb	$-1, %cl
	andb	%cl, %al
	testb	$1, %al
	jne	LBB10_36
## %bb.35:
	.loc	1 0 9                           ## vmm/guest/pid1.c:0:9
	movq	-176(%rbp), %rdx                ## 8-byte Reload
	movq	-192(%rbp), %rsi                ## 8-byte Reload
	.loc	1 156 9                         ## vmm/guest/pid1.c:156:9
	leaq	l___unnamed_102(%rip), %rdi
	callq	___ubsan_handle_pointer_overflow
LBB10_36:
	.loc	1 0 9                           ## vmm/guest/pid1.c:0:9
	movq	-184(%rbp), %rax                ## 8-byte Reload
	.loc	1 156 9                         ## vmm/guest/pid1.c:156:9
	cmpq	$0, %rax
	jne	LBB10_38
## %bb.37:
	.loc	1 0 9                           ## vmm/guest/pid1.c:0:9
	movq	-184(%rbp), %rsi                ## 8-byte Reload
	.loc	1 156 9                         ## vmm/guest/pid1.c:156:9
	leaq	l___unnamed_103(%rip), %rdi
	callq	___ubsan_handle_type_mismatch_v1
LBB10_38:
	.loc	1 0 9                           ## vmm/guest/pid1.c:0:9
	movq	-184(%rbp), %rax                ## 8-byte Reload
	.loc	1 156 9                         ## vmm/guest/pid1.c:156:9
	movb	$0, (%rax)
	.loc	1 157 2 is_stmt 1               ## vmm/guest/pid1.c:157:2
	leaq	_cache.path(%rip), %rax
	.loc	1 157 2 epilogue_begin is_stmt 0 ## vmm/guest/pid1.c:157:2
	addq	$208, %rsp
	popq	%rbp
	retq
Ltmp114:
Lfunc_end10:
	.cfi_endproc
                                        ## -- End function
	.p2align	4                               ## -- Begin function sign_all
_sign_all:                              ## @sign_all
Lfunc_begin11:
	.loc	1 197 0 is_stmt 1               ## vmm/guest/pid1.c:197:0
	.cfi_startproc
## %bb.0:
	pushq	%rbp
	.cfi_def_cfa_offset 16
	.cfi_offset %rbp, -16
	movq	%rsp, %rbp
	.cfi_def_cfa_register %rbp
	subq	$320, %rsp                      ## imm = 0x140
	movb	%dil, %al
	movq	___stack_chk_guard@GOTPCREL(%rip), %rcx
	movq	(%rcx), %rcx
	movq	%rcx, -8(%rbp)
	andb	$1, %al
	movb	%al, -73(%rbp)
Ltmp115:
	.loc	1 198 11 prologue_end           ## vmm/guest/pid1.c:198:11
	movq	$0, -72(%rbp)
	.loc	1 201 6                         ## vmm/guest/pid1.c:201:6
	movl	$24, -80(%rbp)
Ltmp116:
	.loc	1 202 17                        ## vmm/guest/pid1.c:202:17
	xorl	%edi, %edi
	callq	_cache
	movq	%rax, -128(%rbp)                ## 8-byte Spill
	.loc	1 202 27 is_stmt 0              ## vmm/guest/pid1.c:202:27
	movb	-73(%rbp), %al
	movb	%al, -113(%rbp)                 ## 1-byte Spill
	movzbl	%al, %ecx
                                        ## kill: def $rcx killed $ecx
	movq	%rcx, -112(%rbp)                ## 8-byte Spill
	cmpb	$1, %al
	jbe	LBB11_2
## %bb.1:
	.loc	1 0 27                          ## vmm/guest/pid1.c:0:27
	movq	-112(%rbp), %rsi                ## 8-byte Reload
	.loc	1 202 27                        ## vmm/guest/pid1.c:202:27
	leaq	l___unnamed_104(%rip), %rdi
	callq	___ubsan_handle_load_invalid_value
LBB11_2:
	.loc	1 0 27                          ## vmm/guest/pid1.c:0:27
	movq	-128(%rbp), %rdi                ## 8-byte Reload
	movb	-113(%rbp), %al                 ## 1-byte Reload
	.loc	1 202 7                         ## vmm/guest/pid1.c:202:7
	andb	$1, %al
	movzbl	%al, %esi
	callq	_sign_rest
	.loc	1 202 6                         ## vmm/guest/pid1.c:202:6
	testb	$1, %al
	jne	LBB11_4
## %bb.3:
	.loc	1 203 3 is_stmt 1               ## vmm/guest/pid1.c:203:3
	jmp	LBB11_52
Ltmp117:
LBB11_4:
	.loc	1 204 11                        ## vmm/guest/pid1.c:204:11
	movl	$1, -84(%rbp)
LBB11_5:                                ## =>This Inner Loop Header: Depth=1
Ltmp118:
	.loc	1 204 18 is_stmt 0              ## vmm/guest/pid1.c:204:18
	movl	-84(%rbp), %edi
	callq	_cache
	movq	%rax, %rsi
	movl	$33554465, %edi                 ## imm = 0x2000021
	xorl	%eax, %eax
	movl	%eax, %r9d
	movq	%r9, %rdx
	movq	%r9, %rcx
	movq	%r9, %r8
	movq	$0, (%rsp)
	callq	_call
	.loc	1 204 59                        ## vmm/guest/pid1.c:204:59
	cmpq	$0, %rax
Ltmp119:
	.loc	1 204 2                         ## vmm/guest/pid1.c:204:2
	jl	LBB11_12
## %bb.6:                               ##   in Loop: Header=BB11_5 Depth=1
Ltmp120:
	.loc	1 205 24 is_stmt 1              ## vmm/guest/pid1.c:205:24
	movl	-84(%rbp), %edi
	.loc	1 205 18 is_stmt 0              ## vmm/guest/pid1.c:205:18
	callq	_cache
	movq	%rax, %rdi
	.loc	1 205 8                         ## vmm/guest/pid1.c:205:8
	movl	$1, %esi
	callq	_sign_rest
	.loc	1 205 7                         ## vmm/guest/pid1.c:205:7
	testb	$1, %al
	jne	LBB11_8
## %bb.7:
	.loc	1 206 4 is_stmt 1               ## vmm/guest/pid1.c:206:4
	jmp	LBB11_52
LBB11_8:                                ##   in Loop: Header=BB11_5 Depth=1
	.loc	1 205 32                        ## vmm/guest/pid1.c:205:32
	jmp	LBB11_9
Ltmp121:
LBB11_9:                                ##   in Loop: Header=BB11_5 Depth=1
	.loc	1 204 66                        ## vmm/guest/pid1.c:204:66
	movl	-84(%rbp), %eax
	movl	%eax, -136(%rbp)                ## 4-byte Spill
	incl	%eax
	movl	%eax, -132(%rbp)                ## 4-byte Spill
	seto	%al
	xorb	$-1, %al
	testb	$1, %al
	jne	LBB11_11
## %bb.10:                              ##   in Loop: Header=BB11_5 Depth=1
	.loc	1 0 66 is_stmt 0                ## vmm/guest/pid1.c:0:66
	movl	-136(%rbp), %eax                ## 4-byte Reload
	.loc	1 204 66                        ## vmm/guest/pid1.c:204:66
	movl	%eax, %eax
	movl	%eax, %esi
	leaq	l___unnamed_105(%rip), %rdi
	movl	$1, %edx
	callq	___ubsan_handle_add_overflow
LBB11_11:                               ##   in Loop: Header=BB11_5 Depth=1
	.loc	1 0 66                          ## vmm/guest/pid1.c:0:66
	movl	-132(%rbp), %eax                ## 4-byte Reload
	.loc	1 204 66                        ## vmm/guest/pid1.c:204:66
	movl	%eax, -84(%rbp)
	.loc	1 204 2                         ## vmm/guest/pid1.c:204:2
	jmp	LBB11_5
Ltmp122:
LBB11_12:
	.loc	1 207 2 is_stmt 1               ## vmm/guest/pid1.c:207:2
	leaq	-32(%rbp), %rsi
	leaq	-72(%rbp), %rcx
	movl	$33554548, %edi                 ## imm = 0x2000074
	xorl	%eax, %eax
	movl	%eax, %r9d
	movq	%r9, %rdx
	movq	%r9, %r8
	movq	$0, (%rsp)
	callq	_call
	.loc	1 208 6                         ## vmm/guest/pid1.c:208:6
	movq	-72(%rbp), %rax
	movq	%rax, -144(%rbp)                ## 8-byte Spill
	movb	$1, %al
	testb	$1, %al
	jne	LBB11_14
## %bb.13:
	.loc	1 0 6 is_stmt 0                 ## vmm/guest/pid1.c:0:6
	movq	-144(%rbp), %rsi                ## 8-byte Reload
	.loc	1 208 6                         ## vmm/guest/pid1.c:208:6
	leaq	l___unnamed_106(%rip), %rdi
	movl	$1000, %edx                     ## imm = 0x3E8
	callq	___ubsan_handle_divrem_overflow
LBB11_14:
	.loc	1 0 6                           ## vmm/guest/pid1.c:0:6
	movq	-144(%rbp), %rax                ## 8-byte Reload
	.loc	1 208 6                         ## vmm/guest/pid1.c:208:6
	movl	$1000, %ecx                     ## imm = 0x3E8
	xorl	%edx, %edx
                                        ## kill: def $rdx killed $edx
	divq	%rcx
	movq	%rax, -72(%rbp)
Ltmp123:
	.loc	1 209 12 is_stmt 1              ## vmm/guest/pid1.c:209:12
	movl	-80(%rbp), %eax
	movl	%eax, -152(%rbp)                ## 4-byte Spill
	decl	%eax
	movl	%eax, -148(%rbp)                ## 4-byte Spill
	seto	%al
	xorb	$-1, %al
	testb	$1, %al
	jne	LBB11_16
## %bb.15:
	.loc	1 0 12 is_stmt 0                ## vmm/guest/pid1.c:0:12
	movl	-152(%rbp), %eax                ## 4-byte Reload
	.loc	1 209 12                        ## vmm/guest/pid1.c:209:12
	movl	%eax, %eax
	movl	%eax, %esi
	leaq	l___unnamed_107(%rip), %rdi
	movl	$1, %edx
	callq	___ubsan_handle_sub_overflow
LBB11_16:
	.loc	1 0 12                          ## vmm/guest/pid1.c:0:12
	movl	-148(%rbp), %eax                ## 4-byte Reload
	.loc	1 209 12                        ## vmm/guest/pid1.c:209:12
	movl	%eax, -80(%rbp)
	.loc	1 209 17                        ## vmm/guest/pid1.c:209:17
	cltq
	cmpq	$24, %rax
	jb	LBB11_18
## %bb.17:
	.loc	1 0 17                          ## vmm/guest/pid1.c:0:17
	movl	-148(%rbp), %eax                ## 4-byte Reload
	.loc	1 209 17                        ## vmm/guest/pid1.c:209:17
	movl	%eax, %eax
	movl	%eax, %esi
	leaq	l___unnamed_108(%rip), %rdi
	callq	___ubsan_handle_out_of_bounds
LBB11_18:
	.loc	1 0 17                          ## vmm/guest/pid1.c:0:17
	movl	-148(%rbp), %eax                ## 4-byte Reload
	.loc	1 209 17                        ## vmm/guest/pid1.c:209:17
	movslq	%eax, %rdi
	leaq	-64(%rbp,%rdi), %rcx
	movq	%rcx, -176(%rbp)                ## 8-byte Spill
	movq	%rcx, %rax
	movq	%rax, -168(%rbp)                ## 8-byte Spill
	leaq	-64(%rbp), %rsi
	movq	%rsi, -160(%rbp)                ## 8-byte Spill
	testq	%rsi, %rsi
	setne	%al
	testq	%rcx, %rcx
	setne	%dl
	xorb	%dl, %al
	xorb	$1, %al
	movb	$1, %dl
	subq	%rsi, %rcx
	setae	%sil
	setb	%cl
	testq	%rdi, %rdi
	movzbl	%sil, %esi
	movzbl	%cl, %ecx
	cmovnsl	%esi, %ecx
                                        ## kill: def $cl killed $cl killed $ecx
	andb	%dl, %cl
	andb	%cl, %al
	testb	$1, %al
	jne	LBB11_20
## %bb.19:
	.loc	1 0 17                          ## vmm/guest/pid1.c:0:17
	movq	-176(%rbp), %rdx                ## 8-byte Reload
	movq	-160(%rbp), %rsi                ## 8-byte Reload
	.loc	1 209 17                        ## vmm/guest/pid1.c:209:17
	leaq	l___unnamed_109(%rip), %rdi
	callq	___ubsan_handle_pointer_overflow
LBB11_20:
	.loc	1 0 17                          ## vmm/guest/pid1.c:0:17
	movq	-168(%rbp), %rax                ## 8-byte Reload
	.loc	1 209 17                        ## vmm/guest/pid1.c:209:17
	cmpq	$0, %rax
	jne	LBB11_22
## %bb.21:
	.loc	1 0 17                          ## vmm/guest/pid1.c:0:17
	movq	-168(%rbp), %rsi                ## 8-byte Reload
	.loc	1 209 17                        ## vmm/guest/pid1.c:209:17
	leaq	l___unnamed_110(%rip), %rdi
	callq	___ubsan_handle_type_mismatch_v1
LBB11_22:
	.loc	1 0 17                          ## vmm/guest/pid1.c:0:17
	movq	-168(%rbp), %rax                ## 8-byte Reload
	.loc	1 209 17                        ## vmm/guest/pid1.c:209:17
	movb	$10, (%rax)
LBB11_23:                               ## =>This Inner Loop Header: Depth=1
Ltmp124:
	.loc	1 209 25                        ## vmm/guest/pid1.c:209:25
	xorl	%eax, %eax
                                        ## kill: def $al killed $al killed $eax
	cmpl	$0, -80(%rbp)
	movb	%al, -177(%rbp)                 ## 1-byte Spill
	.loc	1 209 27                        ## vmm/guest/pid1.c:209:27
	je	LBB11_25
## %bb.24:                              ##   in Loop: Header=BB11_23 Depth=1
	cmpq	$0, -72(%rbp)
	setne	%al
	movb	%al, -177(%rbp)                 ## 1-byte Spill
Ltmp125:
LBB11_25:                               ##   in Loop: Header=BB11_23 Depth=1
	.loc	1 0 27                          ## vmm/guest/pid1.c:0:27
	movb	-177(%rbp), %al                 ## 1-byte Reload
	.loc	1 209 2                         ## vmm/guest/pid1.c:209:2
	testb	$1, %al
	jne	LBB11_26
	jmp	LBB11_40
LBB11_26:                               ##   in Loop: Header=BB11_23 Depth=1
Ltmp126:
	.loc	1 210 28 is_stmt 1              ## vmm/guest/pid1.c:210:28
	movq	-72(%rbp), %rax
	movq	%rax, -192(%rbp)                ## 8-byte Spill
	.loc	1 210 32 is_stmt 0              ## vmm/guest/pid1.c:210:32
	movb	$1, %al
	testb	$1, %al
	jne	LBB11_28
## %bb.27:                              ##   in Loop: Header=BB11_23 Depth=1
	.loc	1 0 32                          ## vmm/guest/pid1.c:0:32
	movq	-192(%rbp), %rsi                ## 8-byte Reload
	.loc	1 210 32                        ## vmm/guest/pid1.c:210:32
	leaq	l___unnamed_111(%rip), %rdi
	movl	$10, %edx
	callq	___ubsan_handle_divrem_overflow
LBB11_28:                               ##   in Loop: Header=BB11_23 Depth=1
	.loc	1 0 32                          ## vmm/guest/pid1.c:0:32
	movq	-192(%rbp), %rax                ## 8-byte Reload
	.loc	1 210 32                        ## vmm/guest/pid1.c:210:32
	movl	$10, %ecx
	xorl	%edx, %edx
                                        ## kill: def $rdx killed $edx
	divq	%rcx
	.loc	1 210 26                        ## vmm/guest/pid1.c:210:26
	addq	$48, %rdx
	.loc	1 210 15                        ## vmm/guest/pid1.c:210:15
	movb	%dl, %al
	movb	%al, -201(%rbp)                 ## 1-byte Spill
	.loc	1 210 8                         ## vmm/guest/pid1.c:210:8
	movl	-80(%rbp), %eax
	movl	%eax, -200(%rbp)                ## 4-byte Spill
	decl	%eax
	movl	%eax, -196(%rbp)                ## 4-byte Spill
	seto	%al
	xorb	$-1, %al
	testb	$1, %al
	jne	LBB11_30
## %bb.29:                              ##   in Loop: Header=BB11_23 Depth=1
	.loc	1 0 8                           ## vmm/guest/pid1.c:0:8
	movl	-200(%rbp), %eax                ## 4-byte Reload
	.loc	1 210 8                         ## vmm/guest/pid1.c:210:8
	movl	%eax, %eax
	movl	%eax, %esi
	leaq	l___unnamed_112(%rip), %rdi
	movl	$1, %edx
	callq	___ubsan_handle_sub_overflow
LBB11_30:                               ##   in Loop: Header=BB11_23 Depth=1
	.loc	1 0 8                           ## vmm/guest/pid1.c:0:8
	movl	-196(%rbp), %eax                ## 4-byte Reload
	.loc	1 210 8                         ## vmm/guest/pid1.c:210:8
	movl	%eax, -80(%rbp)
	.loc	1 210 13                        ## vmm/guest/pid1.c:210:13
	cltq
	cmpq	$24, %rax
	jb	LBB11_32
## %bb.31:                              ##   in Loop: Header=BB11_23 Depth=1
	.loc	1 0 13                          ## vmm/guest/pid1.c:0:13
	movl	-196(%rbp), %eax                ## 4-byte Reload
	.loc	1 210 13                        ## vmm/guest/pid1.c:210:13
	movl	%eax, %eax
	movl	%eax, %esi
	leaq	l___unnamed_113(%rip), %rdi
	callq	___ubsan_handle_out_of_bounds
LBB11_32:                               ##   in Loop: Header=BB11_23 Depth=1
	.loc	1 0 13                          ## vmm/guest/pid1.c:0:13
	movl	-196(%rbp), %eax                ## 4-byte Reload
	.loc	1 210 13                        ## vmm/guest/pid1.c:210:13
	movslq	%eax, %rdi
	leaq	-64(%rbp,%rdi), %rcx
	movq	%rcx, -232(%rbp)                ## 8-byte Spill
	movq	%rcx, %rax
	movq	%rax, -224(%rbp)                ## 8-byte Spill
	leaq	-64(%rbp), %rsi
	movq	%rsi, -216(%rbp)                ## 8-byte Spill
	testq	%rsi, %rsi
	setne	%al
	testq	%rcx, %rcx
	setne	%dl
	xorb	%dl, %al
	xorb	$1, %al
	movb	$1, %dl
	subq	%rsi, %rcx
	setae	%sil
	setb	%cl
	testq	%rdi, %rdi
	movzbl	%sil, %esi
	movzbl	%cl, %ecx
	cmovnsl	%esi, %ecx
                                        ## kill: def $cl killed $cl killed $ecx
	andb	%dl, %cl
	andb	%cl, %al
	testb	$1, %al
	jne	LBB11_34
## %bb.33:                              ##   in Loop: Header=BB11_23 Depth=1
	.loc	1 0 13                          ## vmm/guest/pid1.c:0:13
	movq	-232(%rbp), %rdx                ## 8-byte Reload
	movq	-216(%rbp), %rsi                ## 8-byte Reload
	.loc	1 210 13                        ## vmm/guest/pid1.c:210:13
	leaq	l___unnamed_114(%rip), %rdi
	callq	___ubsan_handle_pointer_overflow
LBB11_34:                               ##   in Loop: Header=BB11_23 Depth=1
	.loc	1 0 13                          ## vmm/guest/pid1.c:0:13
	movq	-224(%rbp), %rax                ## 8-byte Reload
	.loc	1 210 13                        ## vmm/guest/pid1.c:210:13
	cmpq	$0, %rax
	jne	LBB11_36
## %bb.35:                              ##   in Loop: Header=BB11_23 Depth=1
	.loc	1 0 13                          ## vmm/guest/pid1.c:0:13
	movq	-224(%rbp), %rsi                ## 8-byte Reload
	.loc	1 210 13                        ## vmm/guest/pid1.c:210:13
	leaq	l___unnamed_115(%rip), %rdi
	callq	___ubsan_handle_type_mismatch_v1
LBB11_36:                               ##   in Loop: Header=BB11_23 Depth=1
	.loc	1 0 13                          ## vmm/guest/pid1.c:0:13
	movq	-224(%rbp), %rax                ## 8-byte Reload
	movb	-201(%rbp), %cl                 ## 1-byte Reload
	.loc	1 210 13                        ## vmm/guest/pid1.c:210:13
	movb	%cl, (%rax)
## %bb.37:                              ##   in Loop: Header=BB11_23 Depth=1
	.loc	1 209 39 is_stmt 1              ## vmm/guest/pid1.c:209:39
	movq	-72(%rbp), %rax
	movq	%rax, -240(%rbp)                ## 8-byte Spill
	movb	$1, %al
	testb	$1, %al
	jne	LBB11_39
## %bb.38:                              ##   in Loop: Header=BB11_23 Depth=1
	.loc	1 0 39 is_stmt 0                ## vmm/guest/pid1.c:0:39
	movq	-240(%rbp), %rsi                ## 8-byte Reload
	.loc	1 209 39                        ## vmm/guest/pid1.c:209:39
	leaq	l___unnamed_116(%rip), %rdi
	movl	$10, %edx
	callq	___ubsan_handle_divrem_overflow
LBB11_39:                               ##   in Loop: Header=BB11_23 Depth=1
	.loc	1 0 39                          ## vmm/guest/pid1.c:0:39
	movq	-240(%rbp), %rax                ## 8-byte Reload
	.loc	1 209 39                        ## vmm/guest/pid1.c:209:39
	movl	$10, %ecx
	xorl	%edx, %edx
                                        ## kill: def $rdx killed $edx
	divq	%rcx
	movq	%rax, -72(%rbp)
	.loc	1 209 2                         ## vmm/guest/pid1.c:209:2
	jmp	LBB11_23
Ltmp127:
LBB11_40:
	.loc	1 211 12 is_stmt 1              ## vmm/guest/pid1.c:211:12
	movq	$0, -96(%rbp)
LBB11_41:                               ## =>This Inner Loop Header: Depth=1
Ltmp128:
	.loc	1 211 25 is_stmt 0              ## vmm/guest/pid1.c:211:25
	cmpq	$400, -96(%rbp)                 ## imm = 0x190
Ltmp129:
	.loc	1 211 2                         ## vmm/guest/pid1.c:211:2
	jge	LBB11_52
## %bb.42:                              ##   in Loop: Header=BB11_41 Depth=1
Ltmp130:
	.loc	1 212 13 is_stmt 1              ## vmm/guest/pid1.c:212:13
	movl	$33554437, %edi                 ## imm = 0x2000005
	leaq	L_.str.8(%rip), %rsi
	movl	$513, %edx                      ## imm = 0x201
	movl	$420, %ecx                      ## imm = 0x1A4
	xorl	%eax, %eax
	movl	%eax, %r9d
	movq	%r9, %r8
	movq	$0, (%rsp)
	callq	_call
	.loc	1 212 11 is_stmt 0              ## vmm/guest/pid1.c:212:11
	movq	%rax, -104(%rbp)
	.loc	1 212 71                        ## vmm/guest/pid1.c:212:71
	cmpq	$0, %rax
	jl	LBB11_48
## %bb.43:
Ltmp131:
	.loc	1 213 4 is_stmt 1               ## vmm/guest/pid1.c:213:4
	movq	-104(%rbp), %rax
	movq	%rax, -264(%rbp)                ## 8-byte Spill
	leaq	-64(%rbp), %rax
	movq	%rax, -256(%rbp)                ## 8-byte Spill
	movslq	-80(%rbp), %rax
	movq	%rax, -248(%rbp)                ## 8-byte Spill
	cmpq	$24, %rax
	jbe	LBB11_45
## %bb.44:
	.loc	1 0 4 is_stmt 0                 ## vmm/guest/pid1.c:0:4
	movq	-248(%rbp), %rsi                ## 8-byte Reload
	.loc	1 213 4                         ## vmm/guest/pid1.c:213:4
	leaq	l___unnamed_117(%rip), %rdi
	callq	___ubsan_handle_out_of_bounds
LBB11_45:
	.loc	1 0 4                           ## vmm/guest/pid1.c:0:4
	movq	-248(%rbp), %rdi                ## 8-byte Reload
	movq	-256(%rbp), %rsi                ## 8-byte Reload
	.loc	1 213 4                         ## vmm/guest/pid1.c:213:4
	movq	%rsi, %rcx
	addq	%rdi, %rcx
	movq	%rcx, -288(%rbp)                ## 8-byte Spill
	movq	%rcx, %rax
	movq	%rax, -280(%rbp)                ## 8-byte Spill
	movq	%rsi, %rax
	movq	%rax, -272(%rbp)                ## 8-byte Spill
	testq	%rsi, %rsi
	setne	%al
	testq	%rcx, %rcx
	setne	%dl
	xorb	%dl, %al
	xorb	$1, %al
	movb	$1, %dl
	subq	%rsi, %rcx
	setae	%sil
	setb	%cl
	testq	%rdi, %rdi
	movzbl	%sil, %esi
	movzbl	%cl, %ecx
	cmovnsl	%esi, %ecx
                                        ## kill: def $cl killed $cl killed $ecx
	andb	%dl, %cl
	andb	%cl, %al
	testb	$1, %al
	jne	LBB11_47
## %bb.46:
	.loc	1 0 4                           ## vmm/guest/pid1.c:0:4
	movq	-288(%rbp), %rdx                ## 8-byte Reload
	movq	-272(%rbp), %rsi                ## 8-byte Reload
	.loc	1 213 4                         ## vmm/guest/pid1.c:213:4
	leaq	l___unnamed_118(%rip), %rdi
	callq	___ubsan_handle_pointer_overflow
LBB11_47:
	.loc	1 0 4                           ## vmm/guest/pid1.c:0:4
	movq	-280(%rbp), %rdx                ## 8-byte Reload
	movq	-264(%rbp), %rsi                ## 8-byte Reload
	.loc	1 213 4                         ## vmm/guest/pid1.c:213:4
	movslq	-80(%rbp), %rax
	movl	$24, %ecx
	subq	%rax, %rcx
	movl	$33554436, %edi                 ## imm = 0x2000004
	xorl	%eax, %eax
	movl	%eax, %r9d
	movq	%r9, %r8
	movq	$0, (%rsp)
	callq	_call
	.loc	1 214 4 is_stmt 1               ## vmm/guest/pid1.c:214:4
	jmp	LBB11_52
Ltmp132:
LBB11_48:                               ##   in Loop: Header=BB11_41 Depth=1
	.loc	1 212 74                        ## vmm/guest/pid1.c:212:74
	jmp	LBB11_49
Ltmp133:
LBB11_49:                               ##   in Loop: Header=BB11_41 Depth=1
	.loc	1 211 33                        ## vmm/guest/pid1.c:211:33
	movq	-96(%rbp), %rax
	movq	%rax, -304(%rbp)                ## 8-byte Spill
	incq	%rax
	movq	%rax, -296(%rbp)                ## 8-byte Spill
	seto	%al
	xorb	$-1, %al
	testb	$1, %al
	jne	LBB11_51
## %bb.50:                              ##   in Loop: Header=BB11_41 Depth=1
	.loc	1 0 33 is_stmt 0                ## vmm/guest/pid1.c:0:33
	movq	-304(%rbp), %rsi                ## 8-byte Reload
	.loc	1 211 33                        ## vmm/guest/pid1.c:211:33
	leaq	l___unnamed_119(%rip), %rdi
	movl	$1, %edx
	callq	___ubsan_handle_add_overflow
LBB11_51:                               ##   in Loop: Header=BB11_41 Depth=1
	.loc	1 0 33                          ## vmm/guest/pid1.c:0:33
	movq	-296(%rbp), %rax                ## 8-byte Reload
	.loc	1 211 33                        ## vmm/guest/pid1.c:211:33
	movq	%rax, -96(%rbp)
	.loc	1 211 37                        ## vmm/guest/pid1.c:211:37
	movl	$5000, %edi                     ## imm = 0x1388
	callq	_sleep_us
	.loc	1 211 2                         ## vmm/guest/pid1.c:211:2
	jmp	LBB11_41
Ltmp134:
LBB11_52:
	.loc	1 216 1 is_stmt 1               ## vmm/guest/pid1.c:216:1
	movq	___stack_chk_guard@GOTPCREL(%rip), %rax
	movq	(%rax), %rax
	movq	-8(%rbp), %rcx
	cmpq	%rcx, %rax
	jne	LBB11_54
## %bb.53:
	.loc	1 216 1 epilogue_begin is_stmt 0 ## vmm/guest/pid1.c:216:1
	addq	$320, %rsp                      ## imm = 0x140
	popq	%rbp
	retq
LBB11_54:
	.loc	1 0 0                           ## vmm/guest/pid1.c:0:0
	callq	___stack_chk_fail
Ltmp135:
Lfunc_end11:
	.cfi_endproc
                                        ## -- End function
	.p2align	4                               ## -- Begin function sleep_us
_sleep_us:                              ## @sleep_us
Lfunc_begin12:
	.loc	1 62 0 is_stmt 1                ## vmm/guest/pid1.c:62:0
	.cfi_startproc
## %bb.0:
	pushq	%rbp
	.cfi_def_cfa_offset 16
	.cfi_offset %rbp, -16
	movq	%rsp, %rbp
	.cfi_def_cfa_register %rbp
	subq	$80, %rsp
	movq	___stack_chk_guard@GOTPCREL(%rip), %rax
	movq	(%rax), %rax
	movq	%rax, -8(%rbp)
	movq	%rdi, -40(%rbp)
Ltmp136:
	.loc	1 63 16 prologue_end            ## vmm/guest/pid1.c:63:16
	movq	-40(%rbp), %rax
	movq	%rax, -48(%rbp)                 ## 8-byte Spill
	.loc	1 63 19 is_stmt 0               ## vmm/guest/pid1.c:63:19
	movabsq	$-9223372036854775808, %rcx     ## imm = 0x8000000000000000
	cmpq	%rcx, %rax
	setne	%al
	orb	$-1, %al
	andb	$1, %al
	testb	$1, %al
	jne	LBB12_2
## %bb.1:
	.loc	1 0 19                          ## vmm/guest/pid1.c:0:19
	movq	-48(%rbp), %rsi                 ## 8-byte Reload
	.loc	1 63 19                         ## vmm/guest/pid1.c:63:19
	leaq	l___unnamed_120(%rip), %rdi
	movl	$1000000, %edx                  ## imm = 0xF4240
	callq	___ubsan_handle_divrem_overflow
LBB12_2:
	.loc	1 0 19                          ## vmm/guest/pid1.c:0:19
	movq	-48(%rbp), %rax                 ## 8-byte Reload
	.loc	1 63 19                         ## vmm/guest/pid1.c:63:19
	movl	$1000000, %ecx                  ## imm = 0xF4240
	cqto
	idivq	%rcx
	.loc	1 63 15                         ## vmm/guest/pid1.c:63:15
	movq	%rax, -32(%rbp)
	leaq	-32(%rbp), %rax
	addq	$8, %rax
	movq	%rax, -64(%rbp)                 ## 8-byte Spill
	.loc	1 63 30                         ## vmm/guest/pid1.c:63:30
	movq	-40(%rbp), %rax
	movq	%rax, -56(%rbp)                 ## 8-byte Spill
	.loc	1 63 33                         ## vmm/guest/pid1.c:63:33
	movabsq	$-9223372036854775808, %rcx     ## imm = 0x8000000000000000
	cmpq	%rcx, %rax
	setne	%al
	orb	$-1, %al
	andb	$1, %al
	testb	$1, %al
	jne	LBB12_4
## %bb.3:
	.loc	1 0 33                          ## vmm/guest/pid1.c:0:33
	movq	-56(%rbp), %rsi                 ## 8-byte Reload
	.loc	1 63 33                         ## vmm/guest/pid1.c:63:33
	leaq	l___unnamed_121(%rip), %rdi
	movl	$1000000, %edx                  ## imm = 0xF4240
	callq	___ubsan_handle_divrem_overflow
LBB12_4:
	.loc	1 0 33                          ## vmm/guest/pid1.c:0:33
	movq	-56(%rbp), %rax                 ## 8-byte Reload
	.loc	1 63 33                         ## vmm/guest/pid1.c:63:33
	movl	$1000000, %ecx                  ## imm = 0xF4240
	cqto
	idivq	%rcx
	movq	-64(%rbp), %rax                 ## 8-byte Reload
	.loc	1 63 15                         ## vmm/guest/pid1.c:63:15
	movq	%rdx, (%rax)
	.loc	1 64 2 is_stmt 1                ## vmm/guest/pid1.c:64:2
	leaq	-32(%rbp), %r9
	movl	$33554525, %edi                 ## imm = 0x200005D
	xorl	%eax, %eax
	movl	%eax, %r8d
	movq	%r8, %rsi
	movq	%r8, %rdx
	movq	%r8, %rcx
	movq	$0, (%rsp)
	callq	_call
	.loc	1 65 1                          ## vmm/guest/pid1.c:65:1
	movq	___stack_chk_guard@GOTPCREL(%rip), %rax
	movq	(%rax), %rax
	movq	-8(%rbp), %rcx
	cmpq	%rcx, %rax
	jne	LBB12_6
## %bb.5:
	.loc	1 65 1 epilogue_begin is_stmt 0 ## vmm/guest/pid1.c:65:1
	addq	$80, %rsp
	popq	%rbp
	retq
LBB12_6:
	.loc	1 0 0                           ## vmm/guest/pid1.c:0:0
	callq	___stack_chk_fail
Ltmp137:
Lfunc_end12:
	.cfi_endproc
                                        ## -- End function
	.p2align	4                               ## -- Begin function sign_rest
_sign_rest:                             ## @sign_rest
Lfunc_begin13:
	.loc	1 177 0 is_stmt 1               ## vmm/guest/pid1.c:177:0
	.cfi_startproc
## %bb.0:
	pushq	%rbp
	.cfi_def_cfa_offset 16
	.cfi_offset %rbp, -16
	movq	%rsp, %rbp
	.cfi_def_cfa_register %rbp
	subq	$368, %rsp                      ## imm = 0x170
	movb	%sil, %al
	movq	___stack_chk_guard@GOTPCREL(%rip), %rcx
	movq	(%rcx), %rcx
	movq	%rcx, -8(%rbp)
	movq	%rdi, -168(%rbp)
	andb	$1, %al
	movb	%al, -169(%rbp)
Ltmp138:
	.loc	1 178 7 prologue_end            ## vmm/guest/pid1.c:178:7
	movb	$0, -170(%rbp)
	.loc	1 181 12                        ## vmm/guest/pid1.c:181:12
	movq	-168(%rbp), %rsi
	movl	$33554437, %edi                 ## imm = 0x2000005
	xorl	%eax, %eax
	movl	%eax, %r9d
	movq	%r9, %rdx
	movq	%r9, %rcx
	movq	%r9, %r8
	movq	$0, (%rsp)
	callq	_call
	.loc	1 181 7 is_stmt 0               ## vmm/guest/pid1.c:181:7
	movq	%rax, -184(%rbp)
Ltmp139:
	.loc	1 182 9 is_stmt 1               ## vmm/guest/pid1.c:182:9
	cmpq	$0, -184(%rbp)
	jge	LBB13_2
## %bb.1:
	.loc	1 183 3                         ## vmm/guest/pid1.c:183:3
	movb	$0, -153(%rbp)
	jmp	LBB13_47
Ltmp140:
LBB13_2:
	.loc	1 184 6                         ## vmm/guest/pid1.c:184:6
	movq	-184(%rbp), %rsi
	leaq	-80(%rbp), %rdx
	movl	$33554585, %edi                 ## imm = 0x2000099
	movl	$64, %ecx
	xorl	%eax, %eax
	movl	%eax, %r9d
	movq	%r9, %r8
	movq	$0, (%rsp)
	callq	_call
	.loc	1 184 53 is_stmt 0              ## vmm/guest/pid1.c:184:53
	cmpq	$64, %rax
	.loc	1 184 68                        ## vmm/guest/pid1.c:184:68
	jne	LBB13_44
## %bb.3:
	.loc	1 184 71                        ## vmm/guest/pid1.c:184:71
	movb	$1, %al
	testb	$1, %al
	jne	LBB13_5
	jmp	LBB13_4
LBB13_4:
	leaq	l___unnamed_122(%rip), %rdi
	movl	$6, %esi
	callq	___ubsan_handle_out_of_bounds
LBB13_5:
	.loc	1 0 71                          ## vmm/guest/pid1.c:0:71
	leaq	-80(%rbp), %rdx
	movq	%rdx, -216(%rbp)                ## 8-byte Spill
	.loc	1 184 71                        ## vmm/guest/pid1.c:184:71
	testq	%rdx, %rdx
	setne	%al
	movq	%rdx, %rcx
	addq	$48, %rcx
	movq	%rcx, -208(%rbp)                ## 8-byte Spill
	movq	%rcx, %rsi
	movq	%rsi, -200(%rbp)                ## 8-byte Spill
	setne	%sil
	xorb	%sil, %al
	xorb	$1, %al
	subq	%rdx, %rcx
	setae	%cl
	andb	$-1, %cl
	andb	%cl, %al
	testb	$1, %al
	jne	LBB13_7
## %bb.6:
	.loc	1 0 71                          ## vmm/guest/pid1.c:0:71
	movq	-200(%rbp), %rdx                ## 8-byte Reload
	movq	-216(%rbp), %rsi                ## 8-byte Reload
	.loc	1 184 71                        ## vmm/guest/pid1.c:184:71
	leaq	l___unnamed_123(%rip), %rdi
	callq	___ubsan_handle_pointer_overflow
LBB13_7:
	.loc	1 0 71                          ## vmm/guest/pid1.c:0:71
	movq	-208(%rbp), %rcx                ## 8-byte Reload
	.loc	1 184 71                        ## vmm/guest/pid1.c:184:71
	cmpq	$0, %rcx
	setne	%al
	andq	$15, %rcx
	cmpq	$0, %rcx
	sete	%cl
	andb	%cl, %al
	testb	$1, %al
	jne	LBB13_9
## %bb.8:
	.loc	1 0 71                          ## vmm/guest/pid1.c:0:71
	movq	-208(%rbp), %rsi                ## 8-byte Reload
	.loc	1 184 71                        ## vmm/guest/pid1.c:184:71
	leaq	l___unnamed_124(%rip), %rdi
	callq	___ubsan_handle_type_mismatch_v1
LBB13_9:
	.loc	1 0 71                          ## vmm/guest/pid1.c:0:71
	movq	-208(%rbp), %rax                ## 8-byte Reload
	.loc	1 184 79                        ## vmm/guest/pid1.c:184:79
	cmpq	$4096, (%rax)                   ## imm = 0x1000
	.loc	1 184 87                        ## vmm/guest/pid1.c:184:87
	jne	LBB13_44
## %bb.10:
	.loc	1 185 6 is_stmt 1               ## vmm/guest/pid1.c:185:6
	movq	-184(%rbp), %rax
	movq	%rax, -232(%rbp)                ## 8-byte Spill
	leaq	-96(%rbp), %rax
	movq	%rax, -224(%rbp)                ## 8-byte Spill
	movb	$1, %al
	testb	$1, %al
	jne	LBB13_12
## %bb.11:
	leaq	l___unnamed_125(%rip), %rdi
	movl	$5, %esi
	callq	___ubsan_handle_out_of_bounds
LBB13_12:
	.loc	1 0 6 is_stmt 0                 ## vmm/guest/pid1.c:0:6
	leaq	-80(%rbp), %rdx
	movq	%rdx, -256(%rbp)                ## 8-byte Spill
	.loc	1 185 6                         ## vmm/guest/pid1.c:185:6
	testq	%rdx, %rdx
	setne	%al
	movq	%rdx, %rcx
	addq	$40, %rcx
	movq	%rcx, -248(%rbp)                ## 8-byte Spill
	movq	%rcx, %rsi
	movq	%rsi, -240(%rbp)                ## 8-byte Spill
	setne	%sil
	xorb	%sil, %al
	xorb	$1, %al
	subq	%rdx, %rcx
	setae	%cl
	andb	$-1, %cl
	andb	%cl, %al
	testb	$1, %al
	jne	LBB13_14
## %bb.13:
	.loc	1 0 6                           ## vmm/guest/pid1.c:0:6
	movq	-240(%rbp), %rdx                ## 8-byte Reload
	movq	-256(%rbp), %rsi                ## 8-byte Reload
	.loc	1 185 6                         ## vmm/guest/pid1.c:185:6
	leaq	l___unnamed_126(%rip), %rdi
	callq	___ubsan_handle_pointer_overflow
LBB13_14:
	.loc	1 0 6                           ## vmm/guest/pid1.c:0:6
	movq	-248(%rbp), %rcx                ## 8-byte Reload
	.loc	1 185 6                         ## vmm/guest/pid1.c:185:6
	cmpq	$0, %rcx
	setne	%al
	andq	$7, %rcx
	cmpq	$0, %rcx
	sete	%cl
	andb	%cl, %al
	testb	$1, %al
	jne	LBB13_16
## %bb.15:
	.loc	1 0 6                           ## vmm/guest/pid1.c:0:6
	movq	-248(%rbp), %rsi                ## 8-byte Reload
	.loc	1 185 6                         ## vmm/guest/pid1.c:185:6
	leaq	l___unnamed_127(%rip), %rdi
	callq	___ubsan_handle_type_mismatch_v1
LBB13_16:
	.loc	1 0 6                           ## vmm/guest/pid1.c:0:6
	movq	-224(%rbp), %rdx                ## 8-byte Reload
	movq	-232(%rbp), %rsi                ## 8-byte Reload
	movq	-248(%rbp), %rax                ## 8-byte Reload
	.loc	1 185 6                         ## vmm/guest/pid1.c:185:6
	movq	(%rax), %r8
	addq	$4096, %r8                      ## imm = 0x1000
	subq	$16, %r8
	movl	$33554585, %edi                 ## imm = 0x2000099
	movl	$16, %ecx
	xorl	%eax, %eax
	movl	%eax, %r9d
	movq	$0, (%rsp)
	callq	_call
	.loc	1 185 80                        ## vmm/guest/pid1.c:185:80
	cmpq	$16, %rax
	.loc	1 185 95                        ## vmm/guest/pid1.c:185:95
	jne	LBB13_44
## %bb.17:
	.loc	1 185 98                        ## vmm/guest/pid1.c:185:98
	movb	$1, %al
	testb	$1, %al
	jne	LBB13_19
	jmp	LBB13_18
LBB13_18:
	leaq	l___unnamed_128(%rip), %rdi
	movl	$1, %esi
	callq	___ubsan_handle_out_of_bounds
LBB13_19:
	leaq	-88(%rbp), %rcx
	movq	%rcx, -280(%rbp)                ## 8-byte Spill
	leaq	-96(%rbp), %rdx
	movq	%rdx, -272(%rbp)                ## 8-byte Spill
	movq	%rcx, %rax
	movq	%rax, -264(%rbp)                ## 8-byte Spill
	testq	%rdx, %rdx
	setne	%al
	testq	%rcx, %rcx
	setne	%sil
	xorb	%sil, %al
	xorb	$1, %al
	subq	%rdx, %rcx
	setae	%cl
	andb	$-1, %cl
	andb	%cl, %al
	testb	$1, %al
	jne	LBB13_21
## %bb.20:
	.loc	1 0 98                          ## vmm/guest/pid1.c:0:98
	movq	-264(%rbp), %rdx                ## 8-byte Reload
	movq	-272(%rbp), %rsi                ## 8-byte Reload
	.loc	1 185 98                        ## vmm/guest/pid1.c:185:98
	leaq	l___unnamed_129(%rip), %rdi
	callq	___ubsan_handle_pointer_overflow
LBB13_21:
	.loc	1 0 98                          ## vmm/guest/pid1.c:0:98
	movq	-280(%rbp), %rcx                ## 8-byte Reload
	.loc	1 185 98                        ## vmm/guest/pid1.c:185:98
	cmpq	$0, %rcx
	setne	%al
	andq	$7, %rcx
	cmpq	$0, %rcx
	sete	%cl
	andb	%cl, %al
	testb	$1, %al
	jne	LBB13_23
## %bb.22:
	.loc	1 0 98                          ## vmm/guest/pid1.c:0:98
	movq	-280(%rbp), %rsi                ## 8-byte Reload
	.loc	1 185 98                        ## vmm/guest/pid1.c:185:98
	leaq	l___unnamed_130(%rip), %rdi
	callq	___ubsan_handle_type_mismatch_v1
LBB13_23:
	.loc	1 0 98                          ## vmm/guest/pid1.c:0:98
	movq	-280(%rbp), %rax                ## 8-byte Reload
	.loc	1 185 98                        ## vmm/guest/pid1.c:185:98
	cmpq	$0, (%rax)
	.loc	1 185 95                        ## vmm/guest/pid1.c:185:95
	je	LBB13_44
## %bb.24:
Ltmp141:
	.loc	1 186 12 is_stmt 1              ## vmm/guest/pid1.c:186:12
	movl	$0, -188(%rbp)
LBB13_25:                               ## =>This Inner Loop Header: Depth=1
Ltmp142:
	.loc	1 186 20 is_stmt 0              ## vmm/guest/pid1.c:186:20
	movb	-169(%rbp), %al
	movb	%al, -289(%rbp)                 ## 1-byte Spill
	movzbl	%al, %ecx
                                        ## kill: def $rcx killed $ecx
	movq	%rcx, -288(%rbp)                ## 8-byte Spill
	cmpb	$1, %al
	jbe	LBB13_27
## %bb.26:                              ##   in Loop: Header=BB13_25 Depth=1
	.loc	1 0 20                          ## vmm/guest/pid1.c:0:20
	movq	-288(%rbp), %rsi                ## 8-byte Reload
	.loc	1 186 20                        ## vmm/guest/pid1.c:186:20
	leaq	l___unnamed_131(%rip), %rdi
	callq	___ubsan_handle_load_invalid_value
LBB13_27:                               ##   in Loop: Header=BB13_25 Depth=1
	.loc	1 0 20                          ## vmm/guest/pid1.c:0:20
	movb	-289(%rbp), %cl                 ## 1-byte Reload
	.loc	1 186 28                        ## vmm/guest/pid1.c:186:28
	xorl	%eax, %eax
                                        ## kill: def $al killed $al killed $eax
	testb	$1, %cl
	movb	%al, -290(%rbp)                 ## 1-byte Spill
	jne	LBB13_30
## %bb.28:                              ##   in Loop: Header=BB13_25 Depth=1
	.loc	1 186 33                        ## vmm/guest/pid1.c:186:33
	xorl	%eax, %eax
                                        ## kill: def $al killed $al killed $eax
	cmpl	$80, -188(%rbp)
	movb	%al, -290(%rbp)                 ## 1-byte Spill
	.loc	1 186 38                        ## vmm/guest/pid1.c:186:38
	jge	LBB13_30
## %bb.29:                              ##   in Loop: Header=BB13_25 Depth=1
	.loc	1 186 41                        ## vmm/guest/pid1.c:186:41
	movl	$33554465, %edi                 ## imm = 0x2000021
	leaq	L_.str.6(%rip), %rsi
	xorl	%eax, %eax
	movl	%eax, %r9d
	movq	%r9, %rdx
	movq	%r9, %rcx
	movq	%r9, %r8
	movq	$0, (%rsp)
	callq	_call
	.loc	1 186 87                        ## vmm/guest/pid1.c:186:87
	cmpq	$0, %rax
	setl	%al
	movb	%al, -290(%rbp)                 ## 1-byte Spill
Ltmp143:
LBB13_30:                               ##   in Loop: Header=BB13_25 Depth=1
	.loc	1 0 87                          ## vmm/guest/pid1.c:0:87
	movb	-290(%rbp), %al                 ## 1-byte Reload
	.loc	1 186 3                         ## vmm/guest/pid1.c:186:3
	testb	$1, %al
	jne	LBB13_31
	jmp	LBB13_35
LBB13_31:                               ##   in Loop: Header=BB13_25 Depth=1
Ltmp144:
	.loc	1 187 4 is_stmt 1               ## vmm/guest/pid1.c:187:4
	movl	$25000, %edi                    ## imm = 0x61A8
	callq	_sleep_us
## %bb.32:                              ##   in Loop: Header=BB13_25 Depth=1
	.loc	1 186 93                        ## vmm/guest/pid1.c:186:93
	movl	-188(%rbp), %eax
	movl	%eax, -300(%rbp)                ## 4-byte Spill
	incl	%eax
	movl	%eax, -296(%rbp)                ## 4-byte Spill
	seto	%al
	xorb	$-1, %al
	testb	$1, %al
	jne	LBB13_34
## %bb.33:                              ##   in Loop: Header=BB13_25 Depth=1
	.loc	1 0 93 is_stmt 0                ## vmm/guest/pid1.c:0:93
	movl	-300(%rbp), %eax                ## 4-byte Reload
	.loc	1 186 93                        ## vmm/guest/pid1.c:186:93
	movl	%eax, %eax
	movl	%eax, %esi
	leaq	l___unnamed_132(%rip), %rdi
	movl	$1, %edx
	callq	___ubsan_handle_add_overflow
LBB13_34:                               ##   in Loop: Header=BB13_25 Depth=1
	.loc	1 0 93                          ## vmm/guest/pid1.c:0:93
	movl	-296(%rbp), %eax                ## 4-byte Reload
	.loc	1 186 93                        ## vmm/guest/pid1.c:186:93
	movl	%eax, -188(%rbp)
	.loc	1 186 3                         ## vmm/guest/pid1.c:186:3
	jmp	LBB13_25
Ltmp145:
LBB13_35:
	.loc	1 188 23 is_stmt 1              ## vmm/guest/pid1.c:188:23
	movq	$0, -152(%rbp)
	leaq	-152(%rbp), %rax
	addq	$8, %rax
	movq	%rax, -312(%rbp)                ## 8-byte Spill
	.loc	1 188 49 is_stmt 0              ## vmm/guest/pid1.c:188:49
	movb	$1, %al
	testb	$1, %al
	jne	LBB13_37
## %bb.36:
	leaq	l___unnamed_133(%rip), %rdi
	xorl	%eax, %eax
	movl	%eax, %esi
	callq	___ubsan_handle_out_of_bounds
LBB13_37:
	.loc	1 0 49                          ## vmm/guest/pid1.c:0:49
	movq	-312(%rbp), %rax                ## 8-byte Reload
	.loc	1 188 49                        ## vmm/guest/pid1.c:188:49
	movq	-96(%rbp), %rcx
	.loc	1 188 23                        ## vmm/guest/pid1.c:188:23
	movq	%rcx, (%rax)
	leaq	-152(%rbp), %rax
	addq	$16, %rax
	movq	%rax, -320(%rbp)                ## 8-byte Spill
	.loc	1 188 74                        ## vmm/guest/pid1.c:188:74
	movb	$1, %al
	testb	$1, %al
	jne	LBB13_39
## %bb.38:
	leaq	l___unnamed_134(%rip), %rdi
	movl	$1, %esi
	callq	___ubsan_handle_out_of_bounds
LBB13_39:
	leaq	-88(%rbp), %rcx
	movq	%rcx, -344(%rbp)                ## 8-byte Spill
	leaq	-96(%rbp), %rdx
	movq	%rdx, -336(%rbp)                ## 8-byte Spill
	movq	%rcx, %rax
	movq	%rax, -328(%rbp)                ## 8-byte Spill
	testq	%rdx, %rdx
	setne	%al
	testq	%rcx, %rcx
	setne	%sil
	xorb	%sil, %al
	xorb	$1, %al
	subq	%rdx, %rcx
	setae	%cl
	andb	$-1, %cl
	andb	%cl, %al
	testb	$1, %al
	jne	LBB13_41
## %bb.40:
	.loc	1 0 74                          ## vmm/guest/pid1.c:0:74
	movq	-328(%rbp), %rdx                ## 8-byte Reload
	movq	-336(%rbp), %rsi                ## 8-byte Reload
	.loc	1 188 74                        ## vmm/guest/pid1.c:188:74
	leaq	l___unnamed_135(%rip), %rdi
	callq	___ubsan_handle_pointer_overflow
LBB13_41:
	.loc	1 0 74                          ## vmm/guest/pid1.c:0:74
	movq	-344(%rbp), %rcx                ## 8-byte Reload
	.loc	1 188 74                        ## vmm/guest/pid1.c:188:74
	cmpq	$0, %rcx
	setne	%al
	andq	$7, %rcx
	cmpq	$0, %rcx
	sete	%cl
	andb	%cl, %al
	testb	$1, %al
	jne	LBB13_43
## %bb.42:
	.loc	1 0 74                          ## vmm/guest/pid1.c:0:74
	movq	-344(%rbp), %rsi                ## 8-byte Reload
	.loc	1 188 74                        ## vmm/guest/pid1.c:188:74
	leaq	l___unnamed_136(%rip), %rdi
	callq	___ubsan_handle_type_mismatch_v1
LBB13_43:
	.loc	1 0 74                          ## vmm/guest/pid1.c:0:74
	movq	-320(%rbp), %rax                ## 8-byte Reload
	movq	-344(%rbp), %rcx                ## 8-byte Reload
	.loc	1 188 74                        ## vmm/guest/pid1.c:188:74
	movq	(%rcx), %rcx
	.loc	1 188 23                        ## vmm/guest/pid1.c:188:23
	movq	%rcx, (%rax)
	movq	$0, -128(%rbp)
	leaq	-152(%rbp), %rdi
	addq	$32, %rdi
	xorl	%esi, %esi
	movl	$20, %edx
	callq	_memset
	movl	$0, -100(%rbp)
	.loc	1 189 10 is_stmt 1              ## vmm/guest/pid1.c:189:10
	movq	-184(%rbp), %rsi
	leaq	-152(%rbp), %rcx
	movl	$33554524, %edi                 ## imm = 0x200005C
	movl	$97, %edx
	xorl	%eax, %eax
	movl	%eax, %r9d
	movq	%r9, %r8
	movq	$0, (%rsp)
	callq	_call
	.loc	1 189 66 is_stmt 0              ## vmm/guest/pid1.c:189:66
	cmpq	$0, %rax
	setge	%al
	.loc	1 189 8                         ## vmm/guest/pid1.c:189:8
	andb	$1, %al
	movb	%al, -170(%rbp)
Ltmp146:
LBB13_44:
	.loc	1 191 2 is_stmt 1               ## vmm/guest/pid1.c:191:2
	movq	-184(%rbp), %rsi
	movl	$33554438, %edi                 ## imm = 0x2000006
	xorl	%eax, %eax
	movl	%eax, %r9d
	movq	%r9, %rdx
	movq	%r9, %rcx
	movq	%r9, %r8
	movq	$0, (%rsp)
	callq	_call
	.loc	1 192 9                         ## vmm/guest/pid1.c:192:9
	movb	-170(%rbp), %al
	movb	%al, -353(%rbp)                 ## 1-byte Spill
	movzbl	%al, %ecx
                                        ## kill: def $rcx killed $ecx
	movq	%rcx, -352(%rbp)                ## 8-byte Spill
	cmpb	$1, %al
	jbe	LBB13_46
## %bb.45:
	.loc	1 0 9 is_stmt 0                 ## vmm/guest/pid1.c:0:9
	movq	-352(%rbp), %rsi                ## 8-byte Reload
	.loc	1 192 9                         ## vmm/guest/pid1.c:192:9
	leaq	l___unnamed_137(%rip), %rdi
	callq	___ubsan_handle_load_invalid_value
LBB13_46:
	.loc	1 0 9                           ## vmm/guest/pid1.c:0:9
	movb	-353(%rbp), %al                 ## 1-byte Reload
	.loc	1 192 2                         ## vmm/guest/pid1.c:192:2
	andb	$1, %al
	movb	%al, -153(%rbp)
LBB13_47:
	.loc	1 193 1 is_stmt 1               ## vmm/guest/pid1.c:193:1
	movb	-153(%rbp), %al
	movb	%al, -354(%rbp)                 ## 1-byte Spill
	movq	___stack_chk_guard@GOTPCREL(%rip), %rax
	movq	(%rax), %rax
	movq	-8(%rbp), %rcx
	cmpq	%rcx, %rax
	jne	LBB13_49
## %bb.48:
	.loc	1 0 1 is_stmt 0                 ## vmm/guest/pid1.c:0:1
	movb	-354(%rbp), %al                 ## 1-byte Reload
	.loc	1 193 1                         ## vmm/guest/pid1.c:193:1
	andb	$1, %al
	.loc	1 193 1 epilogue_begin          ## vmm/guest/pid1.c:193:1
	addq	$368, %rsp                      ## imm = 0x170
	popq	%rbp
	retq
LBB13_49:
	.loc	1 0 0                           ## vmm/guest/pid1.c:0:0
	callq	___stack_chk_fail
Ltmp147:
Lfunc_end13:
	.cfi_endproc
                                        ## -- End function
	.section	__TEXT,__cstring,cstring_literals
L_.src:                                 ## @.src
	.asciz	"vmm/guest/pid1.c"

	.section	__DATA,__data
	.p2align	3, 0x0                          ## @0
l___unnamed_1:
	.quad	L_.src
	.long	220                             ## 0xdc
	.long	35                              ## 0x23

	.section	__TEXT,__const
	.p2align	4, 0x0                          ## @start.flags_name
_start.flags_name:
	.asciz	"kern.dyld_flags"

	.p2align	4, 0x0                          ## @start.wanted
_start.wanted:
	.long	20                              ## 0x14
	.long	30                              ## 0x1e
	.long	15                              ## 0xf
	.long	2                               ## 0x2

	.p2align	4, 0x0                          ## @1
l___unnamed_138:
	.short	65535                           ## 0xffff
	.short	0                               ## 0x0
	.asciz	"'const int[4]'"
	.space	1

	.p2align	4, 0x0                          ## @2
l___unnamed_139:
	.short	0                               ## 0x0
	.short	10                              ## 0xa
	.asciz	"'unsigned int'"
	.space	1

	.section	__DATA,__data
	.p2align	4, 0x0                          ## @3
l___unnamed_2:
	.quad	L_.src
	.long	237                             ## 0xed
	.long	42                              ## 0x2a
	.quad	l___unnamed_138
	.quad	l___unnamed_139

	.p2align	3, 0x0                          ## @4
l___unnamed_3:
	.quad	L_.src
	.long	237                             ## 0xed
	.long	42                              ## 0x2a

	.section	__TEXT,__literal16,16byte_literals
	.p2align	3, 0x0                          ## @5
L___unnamed_140:
	.short	0                               ## 0x0
	.short	11                              ## 0xb
	.asciz	"'const int'"

	.section	__DATA,__data
	.p2align	4, 0x0                          ## @6
l___unnamed_4:
	.quad	L_.src
	.long	237                             ## 0xed
	.long	42                              ## 0x2a
	.quad	L___unnamed_140
	.byte	2                               ## 0x2
	.byte	0                               ## 0x0
	.space	6

	.section	__TEXT,__cstring,cstring_literals
L_.str:                                 ## @.str
	.asciz	"uvm.warm="

	.section	__TEXT,__const
	.p2align	3, 0x0                          ## @7
l___unnamed_141:
	.short	0                               ## 0x0
	.short	11                              ## 0xb
	.asciz	"'int'"

	.section	__DATA,__data
	.p2align	4, 0x0                          ## @8
l___unnamed_5:
	.quad	L_.src
	.long	247                             ## 0xf7
	.long	19                              ## 0x13
	.quad	l___unnamed_141
	.quad	l___unnamed_141

	.p2align	2, 0x0                          ## @helpers
_helpers:
	.long	3                               ## 0x3

	.p2align	4, 0x0                          ## @9
l___unnamed_6:
	.quad	L_.src
	.long	247                             ## 0xf7
	.long	10                              ## 0xa
	.quad	l___unnamed_141

	.section	__TEXT,__cstring,cstring_literals
L_.str.1:                               ## @.str.1
	.asciz	"/usr/local/uvm/uvm-init"

L_.str.2:                               ## @.str.2
	.asciz	"init"

	.section	__DATA,__data
	.p2align	4, 0x0                          ## @10
l___unnamed_7:
	.quad	L_.src
	.long	259                             ## 0x103
	.long	53                              ## 0x35
	.quad	l___unnamed_141

	.p2align	4, 0x0                          ## @11
l___unnamed_8:
	.quad	L_.src
	.long	257                             ## 0x101
	.long	57                              ## 0x39
	.quad	l___unnamed_141

	.section	__TEXT,__literal16,16byte_literals
	.p2align	4, 0x0                          ## @__const.start.wait
L___const.start.wait:
	.quad	5                               ## 0x5
	.quad	0                               ## 0x0

	.section	__DATA,__data
	.p2align	4, 0x0                          ## @12
l___unnamed_9:
	.quad	L_.src
	.long	276                             ## 0x114
	.long	28                              ## 0x1c
	.quad	l___unnamed_141
	.quad	l___unnamed_141

	.section	__TEXT,__cstring,cstring_literals
L_.str.3:                               ## @.str.3
	.asciz	"/sbin/launchd.apple"

	.section	__DATA,__data
	.p2align	3, 0x0                          ## @13
l___unnamed_142:
	.quad	L_.src
	.long	282                             ## 0x11a
	.long	1                               ## 0x1

	.section	__TEXT,__const
	.p2align	3, 0x0                          ## @14
l___unnamed_143:
	.short	0                               ## 0x0
	.short	13                              ## 0xd
	.asciz	"'long'"
	.space	1

	.section	__DATA,__data
	.p2align	4, 0x0                          ## @15
l___unnamed_10:
	.quad	L_.src
	.long	35                              ## 0x23
	.long	18                              ## 0x12
	.quad	l___unnamed_143

	.p2align	4, 0x0                          ## @16
l___unnamed_11:
	.quad	L_.src
	.long	56                              ## 0x38
	.long	35                              ## 0x23
	.quad	l___unnamed_141

.zerofill __DATA,__bss,_choice.args,1024,4 ## @choice.args
	.section	__TEXT,__const
_choice.bootargs:                       ## @choice.bootargs
	.asciz	"kern.bootargs"

	.p2align	4, 0x0                          ## @17
l___unnamed_144:
	.short	0                               ## 0x0
	.short	7                               ## 0x7
	.asciz	"'const char'"
	.space	1

	.section	__DATA,__data
	.p2align	4, 0x0                          ## @18
l___unnamed_12:
	.quad	L_.src
	.long	81                              ## 0x51
	.long	29                              ## 0x1d
	.quad	l___unnamed_144
	.byte	0                               ## 0x0
	.byte	0                               ## 0x0
	.space	6

	.p2align	4, 0x0                          ## @19
l___unnamed_13:
	.quad	L_.src
	.long	83                              ## 0x53
	.long	10                              ## 0xa
	.quad	l___unnamed_144
	.byte	0                               ## 0x0
	.byte	0                               ## 0x0
	.space	6

	.p2align	4, 0x0                          ## @20
l___unnamed_14:
	.quad	L_.src
	.long	83                              ## 0x53
	.long	16                              ## 0x10
	.quad	l___unnamed_144
	.byte	0                               ## 0x0
	.byte	0                               ## 0x0
	.space	6

	.p2align	4, 0x0                          ## @21
l___unnamed_15:
	.quad	L_.src
	.long	83                              ## 0x53
	.long	22                              ## 0x16
	.quad	l___unnamed_144
	.byte	0                               ## 0x0
	.byte	0                               ## 0x0
	.space	6

	.p2align	3, 0x0                          ## @22
l___unnamed_16:
	.quad	L_.src
	.long	84                              ## 0x54
	.long	5                               ## 0x5

	.p2align	3, 0x0                          ## @23
l___unnamed_17:
	.quad	L_.src
	.long	84                              ## 0x54
	.long	10                              ## 0xa

	.p2align	4, 0x0                          ## @24
l___unnamed_18:
	.quad	L_.src
	.long	86                              ## 0x56
	.long	7                               ## 0x7
	.quad	l___unnamed_144
	.byte	0                               ## 0x0
	.byte	0                               ## 0x0
	.space	6

	.p2align	4, 0x0                          ## @25
l___unnamed_19:
	.quad	L_.src
	.long	86                              ## 0x56
	.long	13                              ## 0xd
	.quad	l___unnamed_144
	.byte	0                               ## 0x0
	.byte	0                               ## 0x0
	.space	6

	.p2align	4, 0x0                          ## @26
l___unnamed_20:
	.quad	L_.src
	.long	86                              ## 0x56
	.long	25                              ## 0x19
	.quad	l___unnamed_144
	.byte	0                               ## 0x0
	.byte	0                               ## 0x0
	.space	6

	.p2align	4, 0x0                          ## @27
l___unnamed_21:
	.quad	L_.src
	.long	88                              ## 0x58
	.long	10                              ## 0xa
	.quad	l___unnamed_144
	.byte	0                               ## 0x0
	.byte	0                               ## 0x0
	.space	6

	.p2align	4, 0x0                          ## @28
l___unnamed_22:
	.quad	L_.src
	.long	88                              ## 0x58
	.long	23                              ## 0x17
	.quad	l___unnamed_144
	.byte	0                               ## 0x0
	.byte	0                               ## 0x0
	.space	6

	.p2align	4, 0x0                          ## @29
l___unnamed_23:
	.quad	L_.src
	.long	89                              ## 0x59
	.long	10                              ## 0xa
	.quad	l___unnamed_141

	.p2align	3, 0x0                          ## @30
l___unnamed_24:
	.quad	L_.src
	.long	89                              ## 0x59
	.long	19                              ## 0x13

	.p2align	4, 0x0                          ## @31
l___unnamed_25:
	.quad	L_.src
	.long	89                              ## 0x59
	.long	17                              ## 0x11
	.quad	l___unnamed_144
	.byte	0                               ## 0x0
	.byte	0                               ## 0x0
	.space	6

	.p2align	4, 0x0                          ## @32
l___unnamed_26:
	.quad	L_.src
	.long	89                              ## 0x59
	.long	15                              ## 0xf
	.quad	l___unnamed_141

	.p2align	4, 0x0                          ## @33
l___unnamed_27:
	.quad	L_.src
	.long	89                              ## 0x59
	.long	22                              ## 0x16
	.quad	l___unnamed_141

	.p2align	3, 0x0                          ## @34
l___unnamed_28:
	.quad	L_.src
	.long	81                              ## 0x51
	.long	34                              ## 0x22

.zerofill __DATA,__bss,_warm.text,65536,4 ## @warm.text
.zerofill __DATA,__bss,_warm.data,65536,4 ## @warm.data
	.section	__TEXT,__cstring,cstring_literals
L_.str.4:                               ## @.str.4
	.asciz	"/usr/local/uvm/warm"

	.section	__TEXT,__const
	.p2align	4, 0x0                          ## @35
l___unnamed_145:
	.short	65535                           ## 0xffff
	.short	0                               ## 0x0
	.asciz	"'char[65536]'"

	.section	__DATA,__data
	.p2align	4, 0x0                          ## @36
l___unnamed_29:
	.quad	L_.src
	.long	108                             ## 0x6c
	.long	35                              ## 0x23
	.quad	l___unnamed_145
	.quad	l___unnamed_143

	.p2align	3, 0x0                          ## @37
l___unnamed_30:
	.quad	L_.src
	.long	108                             ## 0x6c
	.long	35                              ## 0x23

	.section	__TEXT,__const
	.p2align	3, 0x0                          ## @38
l___unnamed_146:
	.short	0                               ## 0x0
	.short	7                               ## 0x7
	.asciz	"'char'"
	.space	1

	.section	__DATA,__data
	.p2align	4, 0x0                          ## @39
l___unnamed_31:
	.quad	L_.src
	.long	110                             ## 0x6e
	.long	21                              ## 0x15
	.quad	l___unnamed_146
	.byte	0                               ## 0x0
	.byte	0                               ## 0x0
	.space	6

	.p2align	3, 0x0                          ## @40
l___unnamed_32:
	.quad	L_.src
	.long	111                             ## 0x6f
	.long	5                               ## 0x5

	.p2align	4, 0x0                          ## @41
l___unnamed_33:
	.quad	L_.src
	.long	112                             ## 0x70
	.long	3                               ## 0x3
	.quad	l___unnamed_146
	.byte	0                               ## 0x0
	.byte	1                               ## 0x1
	.space	6

	.p2align	4, 0x0                          ## @42
l___unnamed_34:
	.quad	L_.src
	.long	113                             ## 0x71
	.long	7                               ## 0x7
	.quad	l___unnamed_146
	.byte	0                               ## 0x0
	.byte	0                               ## 0x0
	.space	6

	.section	__TEXT,__cstring,cstring_literals
L_.str.5:                               ## @.str.5
	.asciz	"/usr/local/uvm/changed"

L_.str.6:                               ## @.str.6
	.asciz	"/private/var/run/uvm-first-command"

	.section	__DATA,__data
	.p2align	4, 0x0                          ## @43
l___unnamed_35:
	.quad	L_.src
	.long	117                             ## 0x75
	.long	99                              ## 0x63
	.quad	l___unnamed_141

	.p2align	4, 0x0                          ## @44
l___unnamed_36:
	.quad	L_.src
	.long	121                             ## 0x79
	.long	7                               ## 0x7
	.quad	l___unnamed_146
	.byte	0                               ## 0x0
	.byte	0                               ## 0x0
	.space	6

	.p2align	4, 0x0                          ## @45
l___unnamed_37:
	.quad	L_.src
	.long	122                             ## 0x7a
	.long	21                              ## 0x15
	.quad	l___unnamed_141

	.p2align	4, 0x0                          ## @46
l___unnamed_38:
	.quad	L_.src
	.long	122                             ## 0x7a
	.long	24                              ## 0x18
	.quad	l___unnamed_141

	.p2align	3, 0x0                          ## @47
l___unnamed_39:
	.quad	L_.src
	.long	123                             ## 0x7b
	.long	5                               ## 0x5

	.p2align	4, 0x0                          ## @48
l___unnamed_40:
	.quad	L_.src
	.long	126                             ## 0x7e
	.long	7                               ## 0x7
	.quad	l___unnamed_146
	.byte	0                               ## 0x0
	.byte	0                               ## 0x0
	.space	6

	.p2align	4, 0x0                          ## @49
l___unnamed_41:
	.quad	L_.src
	.long	134                             ## 0x86
	.long	11                              ## 0xb
	.quad	l___unnamed_146
	.byte	0                               ## 0x0
	.byte	0                               ## 0x0
	.space	6

	.p2align	4, 0x0                          ## @50
l___unnamed_42:
	.quad	L_.src
	.long	134                             ## 0x86
	.long	27                              ## 0x1b
	.quad	l___unnamed_146
	.byte	0                               ## 0x0
	.byte	0                               ## 0x0
	.space	6

	.section	__TEXT,__const
	.p2align	3, 0x0                          ## @51
l___unnamed_147:
	.short	65535                           ## 0xffff
	.short	0                               ## 0x0
	.asciz	"'long[2]'"

	.section	__DATA,__data
	.p2align	4, 0x0                          ## @52
l___unnamed_43:
	.quad	L_.src
	.long	135                             ## 0x87
	.long	12                              ## 0xc
	.quad	l___unnamed_147
	.quad	l___unnamed_141

	.p2align	3, 0x0                          ## @53
l___unnamed_44:
	.quad	L_.src
	.long	135                             ## 0x87
	.long	12                              ## 0xc

	.p2align	4, 0x0                          ## @54
l___unnamed_45:
	.quad	L_.src
	.long	135                             ## 0x87
	.long	12                              ## 0xc
	.quad	l___unnamed_143
	.byte	3                               ## 0x3
	.byte	0                               ## 0x0
	.space	6

	.p2align	4, 0x0                          ## @55
l___unnamed_46:
	.quad	L_.src
	.long	135                             ## 0x87
	.long	17                              ## 0x11
	.quad	l___unnamed_143

	.p2align	4, 0x0                          ## @56
l___unnamed_47:
	.quad	L_.src
	.long	135                             ## 0x87
	.long	24                              ## 0x18
	.quad	l___unnamed_146
	.byte	0                               ## 0x0
	.byte	0                               ## 0x0
	.space	6

	.p2align	4, 0x0                          ## @57
l___unnamed_48:
	.quad	L_.src
	.long	135                             ## 0x87
	.long	22                              ## 0x16
	.quad	l___unnamed_143

	.p2align	4, 0x0                          ## @58
l___unnamed_49:
	.quad	L_.src
	.long	135                             ## 0x87
	.long	30                              ## 0x1e
	.quad	l___unnamed_143

	.p2align	4, 0x0                          ## @59
l___unnamed_50:
	.quad	L_.src
	.long	135                             ## 0x87
	.long	5                               ## 0x5
	.quad	l___unnamed_147
	.quad	l___unnamed_141

	.p2align	3, 0x0                          ## @60
l___unnamed_51:
	.quad	L_.src
	.long	135                             ## 0x87
	.long	5                               ## 0x5

	.p2align	4, 0x0                          ## @61
l___unnamed_52:
	.quad	L_.src
	.long	135                             ## 0x87
	.long	5                               ## 0x5
	.quad	l___unnamed_143
	.byte	3                               ## 0x3
	.byte	1                               ## 0x1
	.space	6

	.p2align	3, 0x0                          ## @62
l___unnamed_53:
	.quad	L_.src
	.long	134                             ## 0x86
	.long	45                              ## 0x2d

	.p2align	4, 0x0                          ## @63
l___unnamed_54:
	.quad	L_.src
	.long	133                             ## 0x85
	.long	27                              ## 0x1b
	.quad	l___unnamed_141

	.p2align	3, 0x0                          ## @64
l___unnamed_55:
	.quad	L_.src
	.long	133                             ## 0x85
	.long	35                              ## 0x23

	.p2align	4, 0x0                          ## @65
l___unnamed_56:
	.quad	L_.src
	.long	136                             ## 0x88
	.long	27                              ## 0x1b
	.quad	l___unnamed_147
	.quad	l___unnamed_141

	.p2align	4, 0x0                          ## @66
l___unnamed_57:
	.quad	L_.src
	.long	136                             ## 0x88
	.long	32                              ## 0x20
	.quad	l___unnamed_143
	.quad	l___unnamed_141

	.p2align	4, 0x0                          ## @67
l___unnamed_58:
	.quad	L_.src
	.long	136                             ## 0x88
	.long	45                              ## 0x2d
	.quad	l___unnamed_147
	.quad	l___unnamed_141

	.p2align	3, 0x0                          ## @68
l___unnamed_59:
	.quad	L_.src
	.long	136                             ## 0x88
	.long	45                              ## 0x2d

	.p2align	4, 0x0                          ## @69
l___unnamed_60:
	.quad	L_.src
	.long	136                             ## 0x88
	.long	45                              ## 0x2d
	.quad	l___unnamed_143
	.byte	3                               ## 0x3
	.byte	0                               ## 0x0
	.space	6

	.p2align	4, 0x0                          ## @70
l___unnamed_61:
	.quad	L_.src
	.long	136                             ## 0x88
	.long	50                              ## 0x32
	.quad	l___unnamed_143
	.quad	l___unnamed_141

	.p2align	4, 0x0                          ## @71
l___unnamed_62:
	.quad	L_.src
	.long	137                             ## 0x89
	.long	39                              ## 0x27
	.quad	l___unnamed_147
	.quad	l___unnamed_141

	.p2align	3, 0x0                          ## @72
l___unnamed_63:
	.quad	L_.src
	.long	137                             ## 0x89
	.long	39                              ## 0x27

	.p2align	4, 0x0                          ## @73
l___unnamed_64:
	.quad	L_.src
	.long	137                             ## 0x89
	.long	39                              ## 0x27
	.quad	l___unnamed_143
	.byte	3                               ## 0x3
	.byte	0                               ## 0x0
	.space	6

	.p2align	4, 0x0                          ## @74
l___unnamed_65:
	.quad	L_.src
	.long	139                             ## 0x8b
	.long	18                              ## 0x12
	.quad	l___unnamed_147
	.quad	l___unnamed_141

	.p2align	4, 0x0                          ## @75
l___unnamed_66:
	.quad	L_.src
	.long	139                             ## 0x8b
	.long	23                              ## 0x17
	.quad	l___unnamed_143
	.quad	l___unnamed_141

	.p2align	4, 0x0                          ## @76
l___unnamed_67:
	.quad	L_.src
	.long	139                             ## 0x8b
	.long	38                              ## 0x26
	.quad	l___unnamed_147
	.quad	l___unnamed_141

	.p2align	4, 0x0                          ## @77
l___unnamed_68:
	.quad	L_.src
	.long	139                             ## 0x8b
	.long	45                              ## 0x2d
	.quad	l___unnamed_147
	.quad	l___unnamed_141

	.p2align	3, 0x0                          ## @78
l___unnamed_69:
	.quad	L_.src
	.long	139                             ## 0x8b
	.long	45                              ## 0x2d

	.p2align	4, 0x0                          ## @79
l___unnamed_70:
	.quad	L_.src
	.long	139                             ## 0x8b
	.long	45                              ## 0x2d
	.quad	l___unnamed_143
	.byte	3                               ## 0x3
	.byte	0                               ## 0x0
	.space	6

	.p2align	4, 0x0                          ## @80
l___unnamed_71:
	.quad	L_.src
	.long	139                             ## 0x8b
	.long	43                              ## 0x2b
	.quad	l___unnamed_143

	.p2align	4, 0x0                          ## @81
l___unnamed_72:
	.quad	L_.src
	.long	139                             ## 0x8b
	.long	51                              ## 0x33
	.quad	l___unnamed_143
	.quad	l___unnamed_141

	.p2align	4, 0x0                          ## @82
l___unnamed_73:
	.quad	L_.src
	.long	140                             ## 0x8c
	.long	12                              ## 0xc
	.quad	l___unnamed_141

	.p2align	4, 0x0                          ## @83
l___unnamed_74:
	.quad	L_.src
	.long	140                             ## 0x8c
	.long	15                              ## 0xf
	.quad	l___unnamed_141

	.p2align	4, 0x0                          ## @84
l___unnamed_75:
	.quad	L_.src
	.long	141                             ## 0x8d
	.long	5                               ## 0x5
	.quad	l___unnamed_143

	.p2align	4, 0x0                          ## @85
l___unnamed_76:
	.quad	L_.src
	.long	141                             ## 0x8d
	.long	5                               ## 0x5
	.quad	l___unnamed_143

	.p2align	4, 0x0                          ## @86
l___unnamed_77:
	.quad	L_.src
	.long	139                             ## 0x8b
	.long	99                              ## 0x63
	.quad	l___unnamed_143

	.p2align	3, 0x0                          ## @87
l___unnamed_78:
	.quad	L_.src
	.long	108                             ## 0x6c
	.long	64                              ## 0x40

	.p2align	4, 0x0                          ## @88
l___unnamed_79:
	.quad	L_.src
	.long	44                              ## 0x2c
	.long	18                              ## 0x12
	.quad	l___unnamed_143

	.section	__TEXT,__cstring,cstring_literals
L_.str.7:                               ## @.str.7
	.asciz	"                                                                "

	.section	__TEXT,__const
	.p2align	4, 0x0                          ## @89
l___unnamed_148:
	.short	65535                           ## 0xffff
	.short	0                               ## 0x0
	.asciz	"'uint64_t[8]' (aka 'unsigned long long[8]')"

	.section	__DATA,__data
	.p2align	4, 0x0                          ## @90
l___unnamed_80:
	.quad	L_.src
	.long	168                             ## 0xa8
	.long	48                              ## 0x30
	.quad	l___unnamed_148
	.quad	l___unnamed_141

	.p2align	3, 0x0                          ## @91
l___unnamed_81:
	.quad	L_.src
	.long	168                             ## 0xa8
	.long	48                              ## 0x30

	.section	__TEXT,__const
	.p2align	4, 0x0                          ## @92
l___unnamed_149:
	.short	0                               ## 0x0
	.short	12                              ## 0xc
	.asciz	"'uint64_t' (aka 'unsigned long long')"

	.section	__DATA,__data
	.p2align	4, 0x0                          ## @93
l___unnamed_82:
	.quad	L_.src
	.long	168                             ## 0xa8
	.long	48                              ## 0x30
	.quad	l___unnamed_149
	.byte	3                               ## 0x3
	.byte	0                               ## 0x0
	.space	6

	.p2align	4, 0x0                          ## @94
l___unnamed_83:
	.quad	L_.src
	.long	168                             ## 0xa8
	.long	73                              ## 0x49
	.quad	l___unnamed_148
	.quad	l___unnamed_141

	.p2align	3, 0x0                          ## @95
l___unnamed_84:
	.quad	L_.src
	.long	168                             ## 0xa8
	.long	73                              ## 0x49

	.p2align	4, 0x0                          ## @96
l___unnamed_85:
	.quad	L_.src
	.long	168                             ## 0xa8
	.long	73                              ## 0x49
	.quad	l___unnamed_149
	.byte	4                               ## 0x4
	.byte	0                               ## 0x0
	.space	6

	.p2align	4, 0x0                          ## @cache.path
_cache.path:
	.asciz	"/System/Library/dyld/dyld_shared_cache_x86_64h.00"

	.section	__TEXT,__literal16,16byte_literals
	.p2align	3, 0x0                          ## @97
L___unnamed_150:
	.short	65535                           ## 0xffff
	.short	0                               ## 0x0
	.asciz	"'char[50]'"
	.space	1

	.section	__TEXT,__const
	.p2align	4, 0x0                          ## @98
l___unnamed_151:
	.short	0                               ## 0x0
	.short	12                              ## 0xc
	.asciz	"'unsigned long'"

	.section	__DATA,__data
	.p2align	4, 0x0                          ## @99
l___unnamed_86:
	.quad	L_.src
	.long	149                             ## 0x95
	.long	19                              ## 0x13
	.quad	L___unnamed_150
	.quad	l___unnamed_151

	.p2align	3, 0x0                          ## @100
l___unnamed_87:
	.quad	L_.src
	.long	149                             ## 0x95
	.long	19                              ## 0x13

	.p2align	3, 0x0                          ## @101
l___unnamed_88:
	.quad	L_.src
	.long	149                             ## 0x95
	.long	34                              ## 0x22

	.p2align	4, 0x0                          ## @102
l___unnamed_89:
	.quad	L_.src
	.long	150                             ## 0x96
	.long	2                               ## 0x2
	.quad	l___unnamed_146
	.byte	0                               ## 0x0
	.byte	1                               ## 0x1
	.space	6

	.p2align	3, 0x0                          ## @103
l___unnamed_90:
	.quad	L_.src
	.long	150                             ## 0x96
	.long	14                              ## 0xe

	.p2align	4, 0x0                          ## @104
l___unnamed_91:
	.quad	L_.src
	.long	150                             ## 0x96
	.long	14                              ## 0xe
	.quad	l___unnamed_146
	.byte	0                               ## 0x0
	.byte	1                               ## 0x1
	.space	6

	.p2align	3, 0x0                          ## @105
l___unnamed_92:
	.quad	L_.src
	.long	152                             ## 0x98
	.long	6                               ## 0x6

	.p2align	4, 0x0                          ## @106
l___unnamed_93:
	.quad	L_.src
	.long	153                             ## 0x99
	.long	2                               ## 0x2
	.quad	l___unnamed_146
	.byte	0                               ## 0x0
	.byte	1                               ## 0x1
	.space	6

	.p2align	4, 0x0                          ## @107
l___unnamed_94:
	.quad	L_.src
	.long	154                             ## 0x9a
	.long	26                              ## 0x1a
	.quad	l___unnamed_141

	.p2align	4, 0x0                          ## @108
l___unnamed_95:
	.quad	L_.src
	.long	154                             ## 0x9a
	.long	22                              ## 0x16
	.quad	l___unnamed_141

	.p2align	3, 0x0                          ## @109
l___unnamed_96:
	.quad	L_.src
	.long	154                             ## 0x9a
	.long	2                               ## 0x2

	.p2align	4, 0x0                          ## @110
l___unnamed_97:
	.quad	L_.src
	.long	154                             ## 0x9a
	.long	2                               ## 0x2
	.quad	l___unnamed_146
	.byte	0                               ## 0x0
	.byte	1                               ## 0x1
	.space	6

	.p2align	4, 0x0                          ## @111
l___unnamed_98:
	.quad	L_.src
	.long	155                             ## 0x9b
	.long	26                              ## 0x1a
	.quad	l___unnamed_141

	.p2align	4, 0x0                          ## @112
l___unnamed_99:
	.quad	L_.src
	.long	155                             ## 0x9b
	.long	22                              ## 0x16
	.quad	l___unnamed_141

	.p2align	3, 0x0                          ## @113
l___unnamed_100:
	.quad	L_.src
	.long	155                             ## 0x9b
	.long	2                               ## 0x2

	.p2align	4, 0x0                          ## @114
l___unnamed_101:
	.quad	L_.src
	.long	155                             ## 0x9b
	.long	2                               ## 0x2
	.quad	l___unnamed_146
	.byte	0                               ## 0x0
	.byte	1                               ## 0x1
	.space	6

	.p2align	3, 0x0                          ## @115
l___unnamed_102:
	.quad	L_.src
	.long	156                             ## 0x9c
	.long	2                               ## 0x2

	.p2align	4, 0x0                          ## @116
l___unnamed_103:
	.quad	L_.src
	.long	156                             ## 0x9c
	.long	2                               ## 0x2
	.quad	l___unnamed_146
	.byte	0                               ## 0x0
	.byte	1                               ## 0x1
	.space	6

	.section	__TEXT,__const
	.p2align	3, 0x0                          ## @117
l___unnamed_152:
	.short	0                               ## 0x0
	.short	6                               ## 0x6
	.asciz	"'bool'"
	.space	1

	.section	__DATA,__data
	.p2align	4, 0x0                          ## @118
l___unnamed_104:
	.quad	L_.src
	.long	202                             ## 0xca
	.long	27                              ## 0x1b
	.quad	l___unnamed_152

	.p2align	4, 0x0                          ## @119
l___unnamed_105:
	.quad	L_.src
	.long	204                             ## 0xcc
	.long	66                              ## 0x42
	.quad	l___unnamed_141

	.p2align	4, 0x0                          ## @120
l___unnamed_106:
	.quad	L_.src
	.long	208                             ## 0xd0
	.long	6                               ## 0x6
	.quad	l___unnamed_149

	.p2align	4, 0x0                          ## @121
l___unnamed_107:
	.quad	L_.src
	.long	209                             ## 0xd1
	.long	12                              ## 0xc
	.quad	l___unnamed_141

	.section	__TEXT,__literal16,16byte_literals
	.p2align	3, 0x0                          ## @122
L___unnamed_153:
	.short	65535                           ## 0xffff
	.short	0                               ## 0x0
	.asciz	"'char[24]'"
	.space	1

	.section	__DATA,__data
	.p2align	4, 0x0                          ## @123
l___unnamed_108:
	.quad	L_.src
	.long	209                             ## 0xd1
	.long	7                               ## 0x7
	.quad	L___unnamed_153
	.quad	l___unnamed_141

	.p2align	3, 0x0                          ## @124
l___unnamed_109:
	.quad	L_.src
	.long	209                             ## 0xd1
	.long	7                               ## 0x7

	.p2align	4, 0x0                          ## @125
l___unnamed_110:
	.quad	L_.src
	.long	209                             ## 0xd1
	.long	7                               ## 0x7
	.quad	l___unnamed_146
	.byte	0                               ## 0x0
	.byte	1                               ## 0x1
	.space	6

	.p2align	4, 0x0                          ## @126
l___unnamed_111:
	.quad	L_.src
	.long	210                             ## 0xd2
	.long	32                              ## 0x20
	.quad	l___unnamed_149

	.p2align	4, 0x0                          ## @127
l___unnamed_112:
	.quad	L_.src
	.long	210                             ## 0xd2
	.long	8                               ## 0x8
	.quad	l___unnamed_141

	.p2align	4, 0x0                          ## @128
l___unnamed_113:
	.quad	L_.src
	.long	210                             ## 0xd2
	.long	3                               ## 0x3
	.quad	L___unnamed_153
	.quad	l___unnamed_141

	.p2align	3, 0x0                          ## @129
l___unnamed_114:
	.quad	L_.src
	.long	210                             ## 0xd2
	.long	3                               ## 0x3

	.p2align	4, 0x0                          ## @130
l___unnamed_115:
	.quad	L_.src
	.long	210                             ## 0xd2
	.long	3                               ## 0x3
	.quad	l___unnamed_146
	.byte	0                               ## 0x0
	.byte	1                               ## 0x1
	.space	6

	.p2align	4, 0x0                          ## @131
l___unnamed_116:
	.quad	L_.src
	.long	209                             ## 0xd1
	.long	39                              ## 0x27
	.quad	l___unnamed_149

	.section	__TEXT,__cstring,cstring_literals
L_.str.8:                               ## @.str.8
	.asciz	"/private/var/run/uvm-signed"

	.section	__DATA,__data
	.p2align	4, 0x0                          ## @132
l___unnamed_117:
	.quad	L_.src
	.long	213                             ## 0xd5
	.long	4                               ## 0x4
	.quad	L___unnamed_153
	.quad	l___unnamed_141

	.p2align	3, 0x0                          ## @133
l___unnamed_118:
	.quad	L_.src
	.long	213                             ## 0xd5
	.long	4                               ## 0x4

	.p2align	4, 0x0                          ## @134
l___unnamed_119:
	.quad	L_.src
	.long	211                             ## 0xd3
	.long	33                              ## 0x21
	.quad	l___unnamed_143

	.p2align	4, 0x0                          ## @135
l___unnamed_122:
	.quad	L_.src
	.long	184                             ## 0xb8
	.long	71                              ## 0x47
	.quad	l___unnamed_148
	.quad	l___unnamed_141

	.p2align	3, 0x0                          ## @136
l___unnamed_123:
	.quad	L_.src
	.long	184                             ## 0xb8
	.long	71                              ## 0x47

	.p2align	4, 0x0                          ## @137
l___unnamed_124:
	.quad	L_.src
	.long	184                             ## 0xb8
	.long	71                              ## 0x47
	.quad	l___unnamed_149
	.byte	4                               ## 0x4
	.byte	0                               ## 0x0
	.space	6

	.p2align	4, 0x0                          ## @138
l___unnamed_125:
	.quad	L_.src
	.long	185                             ## 0xb9
	.long	6                               ## 0x6
	.quad	l___unnamed_148
	.quad	l___unnamed_141

	.p2align	3, 0x0                          ## @139
l___unnamed_126:
	.quad	L_.src
	.long	185                             ## 0xb9
	.long	6                               ## 0x6

	.p2align	4, 0x0                          ## @140
l___unnamed_127:
	.quad	L_.src
	.long	185                             ## 0xb9
	.long	6                               ## 0x6
	.quad	l___unnamed_149
	.byte	3                               ## 0x3
	.byte	0                               ## 0x0
	.space	6

	.section	__TEXT,__const
	.p2align	4, 0x0                          ## @141
l___unnamed_154:
	.short	65535                           ## 0xffff
	.short	0                               ## 0x0
	.asciz	"'uint64_t[2]' (aka 'unsigned long long[2]')"

	.section	__DATA,__data
	.p2align	4, 0x0                          ## @142
l___unnamed_128:
	.quad	L_.src
	.long	185                             ## 0xb9
	.long	98                              ## 0x62
	.quad	l___unnamed_154
	.quad	l___unnamed_141

	.p2align	3, 0x0                          ## @143
l___unnamed_129:
	.quad	L_.src
	.long	185                             ## 0xb9
	.long	98                              ## 0x62

	.p2align	4, 0x0                          ## @144
l___unnamed_130:
	.quad	L_.src
	.long	185                             ## 0xb9
	.long	98                              ## 0x62
	.quad	l___unnamed_149
	.byte	3                               ## 0x3
	.byte	0                               ## 0x0
	.space	6

	.p2align	4, 0x0                          ## @145
l___unnamed_131:
	.quad	L_.src
	.long	186                             ## 0xba
	.long	20                              ## 0x14
	.quad	l___unnamed_152

	.p2align	4, 0x0                          ## @146
l___unnamed_132:
	.quad	L_.src
	.long	186                             ## 0xba
	.long	93                              ## 0x5d
	.quad	l___unnamed_141

	.p2align	4, 0x0                          ## @147
l___unnamed_133:
	.quad	L_.src
	.long	188                             ## 0xbc
	.long	49                              ## 0x31
	.quad	l___unnamed_154
	.quad	l___unnamed_141

	.p2align	4, 0x0                          ## @148
l___unnamed_134:
	.quad	L_.src
	.long	188                             ## 0xbc
	.long	74                              ## 0x4a
	.quad	l___unnamed_154
	.quad	l___unnamed_141

	.p2align	3, 0x0                          ## @149
l___unnamed_135:
	.quad	L_.src
	.long	188                             ## 0xbc
	.long	74                              ## 0x4a

	.p2align	4, 0x0                          ## @150
l___unnamed_136:
	.quad	L_.src
	.long	188                             ## 0xbc
	.long	74                              ## 0x4a
	.quad	l___unnamed_149
	.byte	3                               ## 0x3
	.byte	0                               ## 0x0
	.space	6

	.p2align	4, 0x0                          ## @151
l___unnamed_137:
	.quad	L_.src
	.long	192                             ## 0xc0
	.long	9                               ## 0x9
	.quad	l___unnamed_152

	.p2align	4, 0x0                          ## @152
l___unnamed_120:
	.quad	L_.src
	.long	63                              ## 0x3f
	.long	19                              ## 0x13
	.quad	l___unnamed_143

	.p2align	4, 0x0                          ## @153
l___unnamed_121:
	.quad	L_.src
	.long	63                              ## 0x3f
	.long	33                              ## 0x21
	.quad	l___unnamed_143

	.no_dead_strip	_start
	.file	4 "/root/.cache/macos-uvm-check/zig-0.15.2/ziglang/lib/libc/include/any-macos-any/_types" "_uint64_t.h"
	.file	5 "/root/.cache/macos-uvm-check/zig-0.15.2/ziglang/lib/libc/include/any-macos-any/sys" "event.h"
	.file	6 "/root/.cache/macos-uvm-check/zig-0.15.2/ziglang/lib/libc/include/any-macos-any/sys/_types" "_int16_t.h"
	.file	7 "/root/.cache/macos-uvm-check/zig-0.15.2/ziglang/lib/libc/include/any-macos-any/_types" "_uint16_t.h"
	.file	8 "/root/.cache/macos-uvm-check/zig-0.15.2/ziglang/lib/libc/include/any-macos-any/_types" "_uint32_t.h"
	.file	9 "/root/.cache/macos-uvm-check/zig-0.15.2/ziglang/lib/libc/include/any-macos-any/i386" "_types.h"
	.file	10 "/root/.cache/macos-uvm-check/zig-0.15.2/ziglang/lib/libc/include/any-macos-any/sys/_types" "_intptr_t.h"
	.file	11 "/root/.cache/macos-uvm-check/zig-0.15.2/ziglang/lib/libc/include/any-macos-any/sys" "_types.h"
	.file	12 "/root/.cache/macos-uvm-check/zig-0.15.2/ziglang/lib/libc/include/any-macos-any/sys/_types" "_off_t.h"
	.file	13 "/root/.cache/macos-uvm-check/zig-0.15.2/ziglang/lib/libc/include/any-macos-any/sys" "fcntl.h"
	.section	__DWARF,__debug_abbrev,regular,debug
Lsection_abbrev:
	.byte	1                               ## Abbreviation Code
	.byte	17                              ## DW_TAG_compile_unit
	.byte	1                               ## DW_CHILDREN_yes
	.byte	37                              ## DW_AT_producer
	.byte	14                              ## DW_FORM_strp
	.byte	19                              ## DW_AT_language
	.byte	5                               ## DW_FORM_data2
	.byte	3                               ## DW_AT_name
	.byte	14                              ## DW_FORM_strp
	.ascii	"\202|"                         ## DW_AT_LLVM_sysroot
	.byte	14                              ## DW_FORM_strp
	.byte	16                              ## DW_AT_stmt_list
	.byte	23                              ## DW_FORM_sec_offset
	.byte	27                              ## DW_AT_comp_dir
	.byte	14                              ## DW_FORM_strp
	.byte	17                              ## DW_AT_low_pc
	.byte	1                               ## DW_FORM_addr
	.byte	18                              ## DW_AT_high_pc
	.byte	6                               ## DW_FORM_data4
	.byte	0                               ## EOM(1)
	.byte	0                               ## EOM(2)
	.byte	2                               ## Abbreviation Code
	.byte	46                              ## DW_TAG_subprogram
	.byte	1                               ## DW_CHILDREN_yes
	.byte	17                              ## DW_AT_low_pc
	.byte	1                               ## DW_FORM_addr
	.byte	18                              ## DW_AT_high_pc
	.byte	6                               ## DW_FORM_data4
	.byte	64                              ## DW_AT_frame_base
	.byte	24                              ## DW_FORM_exprloc
	.byte	3                               ## DW_AT_name
	.byte	14                              ## DW_FORM_strp
	.byte	58                              ## DW_AT_decl_file
	.byte	11                              ## DW_FORM_data1
	.byte	59                              ## DW_AT_decl_line
	.byte	11                              ## DW_FORM_data1
	.byte	39                              ## DW_AT_prototyped
	.byte	25                              ## DW_FORM_flag_present
	.byte	63                              ## DW_AT_external
	.byte	25                              ## DW_FORM_flag_present
	.ascii	"\207\001"                      ## DW_AT_noreturn
	.byte	25                              ## DW_FORM_flag_present
	.byte	0                               ## EOM(1)
	.byte	0                               ## EOM(2)
	.byte	3                               ## Abbreviation Code
	.byte	52                              ## DW_TAG_variable
	.byte	0                               ## DW_CHILDREN_no
	.byte	3                               ## DW_AT_name
	.byte	14                              ## DW_FORM_strp
	.byte	73                              ## DW_AT_type
	.byte	19                              ## DW_FORM_ref4
	.byte	58                              ## DW_AT_decl_file
	.byte	11                              ## DW_FORM_data1
	.byte	59                              ## DW_AT_decl_line
	.byte	11                              ## DW_FORM_data1
	.byte	2                               ## DW_AT_location
	.byte	24                              ## DW_FORM_exprloc
	.byte	0                               ## EOM(1)
	.byte	0                               ## EOM(2)
	.byte	4                               ## Abbreviation Code
	.byte	52                              ## DW_TAG_variable
	.byte	0                               ## DW_CHILDREN_no
	.byte	2                               ## DW_AT_location
	.byte	24                              ## DW_FORM_exprloc
	.byte	3                               ## DW_AT_name
	.byte	14                              ## DW_FORM_strp
	.byte	58                              ## DW_AT_decl_file
	.byte	11                              ## DW_FORM_data1
	.byte	59                              ## DW_AT_decl_line
	.byte	11                              ## DW_FORM_data1
	.byte	73                              ## DW_AT_type
	.byte	19                              ## DW_FORM_ref4
	.byte	0                               ## EOM(1)
	.byte	0                               ## EOM(2)
	.byte	5                               ## Abbreviation Code
	.byte	11                              ## DW_TAG_lexical_block
	.byte	1                               ## DW_CHILDREN_yes
	.byte	17                              ## DW_AT_low_pc
	.byte	1                               ## DW_FORM_addr
	.byte	18                              ## DW_AT_high_pc
	.byte	6                               ## DW_FORM_data4
	.byte	0                               ## EOM(1)
	.byte	0                               ## EOM(2)
	.byte	6                               ## Abbreviation Code
	.byte	52                              ## DW_TAG_variable
	.byte	0                               ## DW_CHILDREN_no
	.byte	2                               ## DW_AT_location
	.byte	24                              ## DW_FORM_exprloc
	.byte	3                               ## DW_AT_name
	.byte	14                              ## DW_FORM_strp
	.byte	58                              ## DW_AT_decl_file
	.byte	11                              ## DW_FORM_data1
	.byte	59                              ## DW_AT_decl_line
	.byte	5                               ## DW_FORM_data2
	.byte	73                              ## DW_AT_type
	.byte	19                              ## DW_FORM_ref4
	.byte	0                               ## EOM(1)
	.byte	0                               ## EOM(2)
	.byte	7                               ## Abbreviation Code
	.byte	11                              ## DW_TAG_lexical_block
	.byte	1                               ## DW_CHILDREN_yes
	.byte	85                              ## DW_AT_ranges
	.byte	23                              ## DW_FORM_sec_offset
	.byte	0                               ## EOM(1)
	.byte	0                               ## EOM(2)
	.byte	8                               ## Abbreviation Code
	.byte	1                               ## DW_TAG_array_type
	.byte	1                               ## DW_CHILDREN_yes
	.byte	73                              ## DW_AT_type
	.byte	19                              ## DW_FORM_ref4
	.byte	0                               ## EOM(1)
	.byte	0                               ## EOM(2)
	.byte	9                               ## Abbreviation Code
	.byte	33                              ## DW_TAG_subrange_type
	.byte	0                               ## DW_CHILDREN_no
	.byte	73                              ## DW_AT_type
	.byte	19                              ## DW_FORM_ref4
	.byte	55                              ## DW_AT_count
	.byte	11                              ## DW_FORM_data1
	.byte	0                               ## EOM(1)
	.byte	0                               ## EOM(2)
	.byte	10                              ## Abbreviation Code
	.byte	38                              ## DW_TAG_const_type
	.byte	0                               ## DW_CHILDREN_no
	.byte	73                              ## DW_AT_type
	.byte	19                              ## DW_FORM_ref4
	.byte	0                               ## EOM(1)
	.byte	0                               ## EOM(2)
	.byte	11                              ## Abbreviation Code
	.byte	36                              ## DW_TAG_base_type
	.byte	0                               ## DW_CHILDREN_no
	.byte	3                               ## DW_AT_name
	.byte	14                              ## DW_FORM_strp
	.byte	62                              ## DW_AT_encoding
	.byte	11                              ## DW_FORM_data1
	.byte	11                              ## DW_AT_byte_size
	.byte	11                              ## DW_FORM_data1
	.byte	0                               ## EOM(1)
	.byte	0                               ## EOM(2)
	.byte	12                              ## Abbreviation Code
	.byte	36                              ## DW_TAG_base_type
	.byte	0                               ## DW_CHILDREN_no
	.byte	3                               ## DW_AT_name
	.byte	14                              ## DW_FORM_strp
	.byte	11                              ## DW_AT_byte_size
	.byte	11                              ## DW_FORM_data1
	.byte	62                              ## DW_AT_encoding
	.byte	11                              ## DW_FORM_data1
	.byte	0                               ## EOM(1)
	.byte	0                               ## EOM(2)
	.byte	13                              ## Abbreviation Code
	.byte	52                              ## DW_TAG_variable
	.byte	0                               ## DW_CHILDREN_no
	.byte	73                              ## DW_AT_type
	.byte	19                              ## DW_FORM_ref4
	.byte	58                              ## DW_AT_decl_file
	.byte	11                              ## DW_FORM_data1
	.byte	59                              ## DW_AT_decl_line
	.byte	11                              ## DW_FORM_data1
	.byte	2                               ## DW_AT_location
	.byte	24                              ## DW_FORM_exprloc
	.byte	0                               ## EOM(1)
	.byte	0                               ## EOM(2)
	.byte	14                              ## Abbreviation Code
	.byte	52                              ## DW_TAG_variable
	.byte	0                               ## DW_CHILDREN_no
	.byte	73                              ## DW_AT_type
	.byte	19                              ## DW_FORM_ref4
	.byte	58                              ## DW_AT_decl_file
	.byte	11                              ## DW_FORM_data1
	.byte	59                              ## DW_AT_decl_line
	.byte	5                               ## DW_FORM_data2
	.byte	2                               ## DW_AT_location
	.byte	24                              ## DW_FORM_exprloc
	.byte	0                               ## EOM(1)
	.byte	0                               ## EOM(2)
	.byte	15                              ## Abbreviation Code
	.byte	46                              ## DW_TAG_subprogram
	.byte	1                               ## DW_CHILDREN_yes
	.byte	17                              ## DW_AT_low_pc
	.byte	1                               ## DW_FORM_addr
	.byte	18                              ## DW_AT_high_pc
	.byte	6                               ## DW_FORM_data4
	.byte	64                              ## DW_AT_frame_base
	.byte	24                              ## DW_FORM_exprloc
	.byte	3                               ## DW_AT_name
	.byte	14                              ## DW_FORM_strp
	.byte	58                              ## DW_AT_decl_file
	.byte	11                              ## DW_FORM_data1
	.byte	59                              ## DW_AT_decl_line
	.byte	11                              ## DW_FORM_data1
	.byte	39                              ## DW_AT_prototyped
	.byte	25                              ## DW_FORM_flag_present
	.byte	73                              ## DW_AT_type
	.byte	19                              ## DW_FORM_ref4
	.byte	0                               ## EOM(1)
	.byte	0                               ## EOM(2)
	.byte	16                              ## Abbreviation Code
	.byte	5                               ## DW_TAG_formal_parameter
	.byte	0                               ## DW_CHILDREN_no
	.byte	2                               ## DW_AT_location
	.byte	24                              ## DW_FORM_exprloc
	.byte	3                               ## DW_AT_name
	.byte	14                              ## DW_FORM_strp
	.byte	58                              ## DW_AT_decl_file
	.byte	11                              ## DW_FORM_data1
	.byte	59                              ## DW_AT_decl_line
	.byte	11                              ## DW_FORM_data1
	.byte	73                              ## DW_AT_type
	.byte	19                              ## DW_FORM_ref4
	.byte	0                               ## EOM(1)
	.byte	0                               ## EOM(2)
	.byte	17                              ## Abbreviation Code
	.byte	33                              ## DW_TAG_subrange_type
	.byte	0                               ## DW_CHILDREN_no
	.byte	73                              ## DW_AT_type
	.byte	19                              ## DW_FORM_ref4
	.byte	55                              ## DW_AT_count
	.byte	5                               ## DW_FORM_data2
	.byte	0                               ## EOM(1)
	.byte	0                               ## EOM(2)
	.byte	18                              ## Abbreviation Code
	.byte	46                              ## DW_TAG_subprogram
	.byte	1                               ## DW_CHILDREN_yes
	.byte	17                              ## DW_AT_low_pc
	.byte	1                               ## DW_FORM_addr
	.byte	18                              ## DW_AT_high_pc
	.byte	6                               ## DW_FORM_data4
	.byte	64                              ## DW_AT_frame_base
	.byte	24                              ## DW_FORM_exprloc
	.byte	3                               ## DW_AT_name
	.byte	14                              ## DW_FORM_strp
	.byte	58                              ## DW_AT_decl_file
	.byte	11                              ## DW_FORM_data1
	.byte	59                              ## DW_AT_decl_line
	.byte	11                              ## DW_FORM_data1
	.byte	39                              ## DW_AT_prototyped
	.byte	25                              ## DW_FORM_flag_present
	.byte	0                               ## EOM(1)
	.byte	0                               ## EOM(2)
	.byte	19                              ## Abbreviation Code
	.byte	33                              ## DW_TAG_subrange_type
	.byte	0                               ## DW_CHILDREN_no
	.byte	73                              ## DW_AT_type
	.byte	19                              ## DW_FORM_ref4
	.byte	55                              ## DW_AT_count
	.byte	6                               ## DW_FORM_data4
	.byte	0                               ## EOM(1)
	.byte	0                               ## EOM(2)
	.byte	20                              ## Abbreviation Code
	.byte	4                               ## DW_TAG_enumeration_type
	.byte	1                               ## DW_CHILDREN_yes
	.byte	73                              ## DW_AT_type
	.byte	19                              ## DW_FORM_ref4
	.byte	11                              ## DW_AT_byte_size
	.byte	11                              ## DW_FORM_data1
	.byte	58                              ## DW_AT_decl_file
	.byte	11                              ## DW_FORM_data1
	.byte	59                              ## DW_AT_decl_line
	.byte	11                              ## DW_FORM_data1
	.byte	0                               ## EOM(1)
	.byte	0                               ## EOM(2)
	.byte	21                              ## Abbreviation Code
	.byte	40                              ## DW_TAG_enumerator
	.byte	0                               ## DW_CHILDREN_no
	.byte	3                               ## DW_AT_name
	.byte	14                              ## DW_FORM_strp
	.byte	28                              ## DW_AT_const_value
	.byte	15                              ## DW_FORM_udata
	.byte	0                               ## EOM(1)
	.byte	0                               ## EOM(2)
	.byte	22                              ## Abbreviation Code
	.byte	40                              ## DW_TAG_enumerator
	.byte	0                               ## DW_CHILDREN_no
	.byte	3                               ## DW_AT_name
	.byte	14                              ## DW_FORM_strp
	.byte	28                              ## DW_AT_const_value
	.byte	13                              ## DW_FORM_sdata
	.byte	0                               ## EOM(1)
	.byte	0                               ## EOM(2)
	.byte	23                              ## Abbreviation Code
	.byte	15                              ## DW_TAG_pointer_type
	.byte	0                               ## DW_CHILDREN_no
	.byte	0                               ## EOM(1)
	.byte	0                               ## EOM(2)
	.byte	24                              ## Abbreviation Code
	.byte	15                              ## DW_TAG_pointer_type
	.byte	0                               ## DW_CHILDREN_no
	.byte	73                              ## DW_AT_type
	.byte	19                              ## DW_FORM_ref4
	.byte	0                               ## EOM(1)
	.byte	0                               ## EOM(2)
	.byte	25                              ## Abbreviation Code
	.byte	21                              ## DW_TAG_subroutine_type
	.byte	1                               ## DW_CHILDREN_yes
	.byte	39                              ## DW_AT_prototyped
	.byte	25                              ## DW_FORM_flag_present
	.byte	0                               ## EOM(1)
	.byte	0                               ## EOM(2)
	.byte	26                              ## Abbreviation Code
	.byte	5                               ## DW_TAG_formal_parameter
	.byte	0                               ## DW_CHILDREN_no
	.byte	73                              ## DW_AT_type
	.byte	19                              ## DW_FORM_ref4
	.byte	0                               ## EOM(1)
	.byte	0                               ## EOM(2)
	.byte	27                              ## Abbreviation Code
	.byte	22                              ## DW_TAG_typedef
	.byte	0                               ## DW_CHILDREN_no
	.byte	73                              ## DW_AT_type
	.byte	19                              ## DW_FORM_ref4
	.byte	3                               ## DW_AT_name
	.byte	14                              ## DW_FORM_strp
	.byte	58                              ## DW_AT_decl_file
	.byte	11                              ## DW_FORM_data1
	.byte	59                              ## DW_AT_decl_line
	.byte	11                              ## DW_FORM_data1
	.byte	0                               ## EOM(1)
	.byte	0                               ## EOM(2)
	.byte	28                              ## Abbreviation Code
	.byte	46                              ## DW_TAG_subprogram
	.byte	1                               ## DW_CHILDREN_yes
	.byte	17                              ## DW_AT_low_pc
	.byte	1                               ## DW_FORM_addr
	.byte	18                              ## DW_AT_high_pc
	.byte	6                               ## DW_FORM_data4
	.byte	64                              ## DW_AT_frame_base
	.byte	24                              ## DW_FORM_exprloc
	.byte	3                               ## DW_AT_name
	.byte	14                              ## DW_FORM_strp
	.byte	58                              ## DW_AT_decl_file
	.byte	11                              ## DW_FORM_data1
	.byte	59                              ## DW_AT_decl_line
	.byte	11                              ## DW_FORM_data1
	.byte	39                              ## DW_AT_prototyped
	.byte	25                              ## DW_FORM_flag_present
	.byte	73                              ## DW_AT_type
	.byte	19                              ## DW_FORM_ref4
	.byte	63                              ## DW_AT_external
	.byte	25                              ## DW_FORM_flag_present
	.byte	0                               ## EOM(1)
	.byte	0                               ## EOM(2)
	.byte	29                              ## Abbreviation Code
	.byte	19                              ## DW_TAG_structure_type
	.byte	1                               ## DW_CHILDREN_yes
	.byte	11                              ## DW_AT_byte_size
	.byte	11                              ## DW_FORM_data1
	.byte	58                              ## DW_AT_decl_file
	.byte	11                              ## DW_FORM_data1
	.byte	59                              ## DW_AT_decl_line
	.byte	11                              ## DW_FORM_data1
	.byte	0                               ## EOM(1)
	.byte	0                               ## EOM(2)
	.byte	30                              ## Abbreviation Code
	.byte	13                              ## DW_TAG_member
	.byte	0                               ## DW_CHILDREN_no
	.byte	3                               ## DW_AT_name
	.byte	14                              ## DW_FORM_strp
	.byte	73                              ## DW_AT_type
	.byte	19                              ## DW_FORM_ref4
	.byte	58                              ## DW_AT_decl_file
	.byte	11                              ## DW_FORM_data1
	.byte	59                              ## DW_AT_decl_line
	.byte	11                              ## DW_FORM_data1
	.byte	56                              ## DW_AT_data_member_location
	.byte	11                              ## DW_FORM_data1
	.byte	0                               ## EOM(1)
	.byte	0                               ## EOM(2)
	.byte	31                              ## Abbreviation Code
	.byte	53                              ## DW_TAG_volatile_type
	.byte	0                               ## DW_CHILDREN_no
	.byte	73                              ## DW_AT_type
	.byte	19                              ## DW_FORM_ref4
	.byte	0                               ## EOM(1)
	.byte	0                               ## EOM(2)
	.byte	32                              ## Abbreviation Code
	.byte	19                              ## DW_TAG_structure_type
	.byte	1                               ## DW_CHILDREN_yes
	.byte	3                               ## DW_AT_name
	.byte	14                              ## DW_FORM_strp
	.byte	11                              ## DW_AT_byte_size
	.byte	11                              ## DW_FORM_data1
	.byte	58                              ## DW_AT_decl_file
	.byte	11                              ## DW_FORM_data1
	.byte	59                              ## DW_AT_decl_line
	.byte	11                              ## DW_FORM_data1
	.ascii	"\210\001"                      ## DW_AT_alignment
	.byte	15                              ## DW_FORM_udata
	.byte	0                               ## EOM(1)
	.byte	0                               ## EOM(2)
	.byte	33                              ## Abbreviation Code
	.byte	19                              ## DW_TAG_structure_type
	.byte	1                               ## DW_CHILDREN_yes
	.byte	3                               ## DW_AT_name
	.byte	14                              ## DW_FORM_strp
	.byte	11                              ## DW_AT_byte_size
	.byte	11                              ## DW_FORM_data1
	.byte	58                              ## DW_AT_decl_file
	.byte	11                              ## DW_FORM_data1
	.byte	59                              ## DW_AT_decl_line
	.byte	5                               ## DW_FORM_data2
	.byte	0                               ## EOM(1)
	.byte	0                               ## EOM(2)
	.byte	34                              ## Abbreviation Code
	.byte	13                              ## DW_TAG_member
	.byte	0                               ## DW_CHILDREN_no
	.byte	3                               ## DW_AT_name
	.byte	14                              ## DW_FORM_strp
	.byte	73                              ## DW_AT_type
	.byte	19                              ## DW_FORM_ref4
	.byte	58                              ## DW_AT_decl_file
	.byte	11                              ## DW_FORM_data1
	.byte	59                              ## DW_AT_decl_line
	.byte	5                               ## DW_FORM_data2
	.byte	56                              ## DW_AT_data_member_location
	.byte	11                              ## DW_FORM_data1
	.byte	0                               ## EOM(1)
	.byte	0                               ## EOM(2)
	.byte	35                              ## Abbreviation Code
	.byte	22                              ## DW_TAG_typedef
	.byte	0                               ## DW_CHILDREN_no
	.byte	73                              ## DW_AT_type
	.byte	19                              ## DW_FORM_ref4
	.byte	3                               ## DW_AT_name
	.byte	14                              ## DW_FORM_strp
	.byte	58                              ## DW_AT_decl_file
	.byte	11                              ## DW_FORM_data1
	.byte	59                              ## DW_AT_decl_line
	.byte	5                               ## DW_FORM_data2
	.byte	0                               ## EOM(1)
	.byte	0                               ## EOM(2)
	.byte	0                               ## EOM(3)
	.section	__DWARF,__debug_info,regular,debug
Lsection_info:
Lcu_begin0:
.set Lset0, Ldebug_info_end0-Ldebug_info_start0 ## Length of Unit
	.long	Lset0
Ldebug_info_start0:
	.short	4                               ## DWARF version number
.set Lset1, Lsection_abbrev-Lsection_abbrev ## Offset Into Abbrev. Section
	.long	Lset1
	.byte	8                               ## Address Size (in bytes)
	.byte	1                               ## Abbrev [1] 0xb:0xc3b DW_TAG_compile_unit
	.long	0                               ## DW_AT_producer
	.short	29                              ## DW_AT_language
	.long	105                             ## DW_AT_name
	.long	122                             ## DW_AT_LLVM_sysroot
.set Lset2, Lline_table_start0-Lsection_line ## DW_AT_stmt_list
	.long	Lset2
	.long	124                             ## DW_AT_comp_dir
	.quad	Lfunc_begin0                    ## DW_AT_low_pc
.set Lset3, Lfunc_end13-Lfunc_begin0    ## DW_AT_high_pc
	.long	Lset3
	.byte	2                               ## Abbrev [2] 0x2e:0x15a DW_TAG_subprogram
	.quad	Lfunc_begin1                    ## DW_AT_low_pc
.set Lset4, Lfunc_end1-Lfunc_begin1     ## DW_AT_high_pc
	.long	Lset4
	.byte	1                               ## DW_AT_frame_base
	.byte	86
	.long	512                             ## DW_AT_name
	.byte	1                               ## DW_AT_decl_file
	.byte	225                             ## DW_AT_decl_line
                                        ## DW_AT_prototyped
                                        ## DW_AT_external
                                        ## DW_AT_noreturn
	.byte	3                               ## Abbrev [3] 0x43:0x15 DW_TAG_variable
	.long	145                             ## DW_AT_name
	.long	392                             ## DW_AT_type
	.byte	1                               ## DW_AT_decl_file
	.byte	227                             ## DW_AT_decl_line
	.byte	9                               ## DW_AT_location
	.byte	3
	.quad	_start.flags_name
	.byte	3                               ## Abbrev [3] 0x58:0x15 DW_TAG_variable
	.long	181                             ## DW_AT_name
	.long	423                             ## DW_AT_type
	.byte	1                               ## DW_AT_decl_file
	.byte	235                             ## DW_AT_decl_line
	.byte	9                               ## DW_AT_location
	.byte	3
	.quad	_start.wanted
	.byte	4                               ## Abbrev [4] 0x6d:0xe DW_TAG_variable
	.byte	2                               ## DW_AT_location
	.byte	145
	.byte	120
	.long	616                             ## DW_AT_name
	.byte	1                               ## DW_AT_decl_file
	.byte	228                             ## DW_AT_decl_line
	.long	2724                            ## DW_AT_type
	.byte	4                               ## Abbrev [4] 0x7b:0xe DW_TAG_variable
	.byte	2                               ## DW_AT_location
	.byte	145
	.byte	112
	.long	650                             ## DW_AT_name
	.byte	1                               ## DW_AT_decl_file
	.byte	233                             ## DW_AT_decl_line
	.long	1564                            ## DW_AT_type
	.byte	4                               ## Abbrev [4] 0x89:0xe DW_TAG_variable
	.byte	2                               ## DW_AT_location
	.byte	145
	.byte	72
	.long	764                             ## DW_AT_name
	.byte	1                               ## DW_AT_decl_file
	.byte	246                             ## DW_AT_decl_line
	.long	440                             ## DW_AT_type
	.byte	5                               ## Abbrev [5] 0x97:0x38 DW_TAG_lexical_block
	.quad	Ltmp7                           ## DW_AT_low_pc
.set Lset5, Ltmp12-Ltmp7                ## DW_AT_high_pc
	.long	Lset5
	.byte	4                               ## Abbrev [4] 0xa4:0xe DW_TAG_variable
	.byte	2                               ## DW_AT_location
	.byte	145
	.byte	108
	.long	653                             ## DW_AT_name
	.byte	1                               ## DW_AT_decl_file
	.byte	236                             ## DW_AT_decl_line
	.long	1536                            ## DW_AT_type
	.byte	5                               ## Abbrev [5] 0xb2:0x1c DW_TAG_lexical_block
	.quad	Ltmp10                          ## DW_AT_low_pc
.set Lset6, Ltmp11-Ltmp10               ## DW_AT_high_pc
	.long	Lset6
	.byte	4                               ## Abbrev [4] 0xbf:0xe DW_TAG_variable
	.byte	2                               ## DW_AT_location
	.byte	145
	.byte	76
	.long	655                             ## DW_AT_name
	.byte	1                               ## DW_AT_decl_file
	.byte	237                             ## DW_AT_decl_line
	.long	2742                            ## DW_AT_type
	.byte	0                               ## End Of Children Mark
	.byte	0                               ## End Of Children Mark
	.byte	5                               ## Abbrev [5] 0xcf:0xb8 DW_TAG_lexical_block
	.quad	Ltmp14                          ## DW_AT_low_pc
.set Lset7, Ltmp41-Ltmp14               ## DW_AT_high_pc
	.long	Lset7
	.byte	4                               ## Abbrev [4] 0xdc:0xe DW_TAG_variable
	.byte	2                               ## DW_AT_location
	.byte	145
	.byte	68
	.long	770                             ## DW_AT_name
	.byte	1                               ## DW_AT_decl_file
	.byte	250                             ## DW_AT_decl_line
	.long	440                             ## DW_AT_type
	.byte	5                               ## Abbrev [5] 0xea:0x9c DW_TAG_lexical_block
	.quad	Ltmp15                          ## DW_AT_low_pc
.set Lset8, Ltmp40-Ltmp15               ## DW_AT_high_pc
	.long	Lset8
	.byte	4                               ## Abbrev [4] 0xf7:0xe DW_TAG_variable
	.byte	2                               ## DW_AT_location
	.byte	145
	.byte	64
	.long	776                             ## DW_AT_name
	.byte	1                               ## DW_AT_decl_file
	.byte	251                             ## DW_AT_decl_line
	.long	440                             ## DW_AT_type
	.byte	4                               ## Abbrev [4] 0x105:0xf DW_TAG_variable
	.byte	3                               ## DW_AT_location
	.byte	145
	.ascii	"\270\177"
	.long	783                             ## DW_AT_name
	.byte	1                               ## DW_AT_decl_file
	.byte	252                             ## DW_AT_decl_line
	.long	1564                            ## DW_AT_type
	.byte	4                               ## Abbrev [4] 0x114:0xf DW_TAG_variable
	.byte	3                               ## DW_AT_location
	.byte	145
	.ascii	"\260\177"
	.long	787                             ## DW_AT_name
	.byte	1                               ## DW_AT_decl_file
	.byte	252                             ## DW_AT_decl_line
	.long	1564                            ## DW_AT_type
	.byte	5                               ## Abbrev [5] 0x123:0x3c DW_TAG_lexical_block
	.quad	Ltmp18                          ## DW_AT_low_pc
.set Lset9, Ltmp29-Ltmp18               ## DW_AT_high_pc
	.long	Lset9
	.byte	6                               ## Abbrev [6] 0x130:0x10 DW_TAG_variable
	.byte	3                               ## DW_AT_location
	.byte	145
	.ascii	"\254\177"
	.long	653                             ## DW_AT_name
	.byte	1                               ## DW_AT_decl_file
	.short	257                             ## DW_AT_decl_line
	.long	440                             ## DW_AT_type
	.byte	5                               ## Abbrev [5] 0x140:0x1e DW_TAG_lexical_block
	.quad	Ltmp22                          ## DW_AT_low_pc
.set Lset10, Ltmp26-Ltmp22              ## DW_AT_high_pc
	.long	Lset10
	.byte	6                               ## Abbrev [6] 0x14d:0x10 DW_TAG_variable
	.byte	3                               ## DW_AT_location
	.byte	145
	.ascii	"\250\177"
	.long	612                             ## DW_AT_name
	.byte	1                               ## DW_AT_decl_file
	.short	259                             ## DW_AT_decl_line
	.long	440                             ## DW_AT_type
	.byte	0                               ## End Of Children Mark
	.byte	0                               ## End Of Children Mark
	.byte	7                               ## Abbrev [7] 0x15f:0x26 DW_TAG_lexical_block
.set Lset11, Ldebug_ranges0-Ldebug_range ## DW_AT_ranges
	.long	Lset11
	.byte	6                               ## Abbrev [6] 0x164:0x10 DW_TAG_variable
	.byte	3                               ## DW_AT_location
	.byte	145
	.ascii	"\210\177"
	.long	655                             ## DW_AT_name
	.byte	1                               ## DW_AT_decl_file
	.short	269                             ## DW_AT_decl_line
	.long	2742                            ## DW_AT_type
	.byte	6                               ## Abbrev [6] 0x174:0x10 DW_TAG_variable
	.byte	3                               ## DW_AT_location
	.byte	145
	.ascii	"\360~"
	.long	793                             ## DW_AT_name
	.byte	1                               ## DW_AT_decl_file
	.short	270                             ## DW_AT_decl_line
	.long	2893                            ## DW_AT_type
	.byte	0                               ## End Of Children Mark
	.byte	0                               ## End Of Children Mark
	.byte	0                               ## End Of Children Mark
	.byte	0                               ## End Of Children Mark
	.byte	8                               ## Abbrev [8] 0x188:0xc DW_TAG_array_type
	.long	404                             ## DW_AT_type
	.byte	9                               ## Abbrev [9] 0x18d:0x6 DW_TAG_subrange_type
	.long	416                             ## DW_AT_type
	.byte	16                              ## DW_AT_count
	.byte	0                               ## End Of Children Mark
	.byte	10                              ## Abbrev [10] 0x194:0x5 DW_TAG_const_type
	.long	409                             ## DW_AT_type
	.byte	11                              ## Abbrev [11] 0x199:0x7 DW_TAG_base_type
	.long	156                             ## DW_AT_name
	.byte	6                               ## DW_AT_encoding
	.byte	1                               ## DW_AT_byte_size
	.byte	12                              ## Abbrev [12] 0x1a0:0x7 DW_TAG_base_type
	.long	161                             ## DW_AT_name
	.byte	8                               ## DW_AT_byte_size
	.byte	7                               ## DW_AT_encoding
	.byte	8                               ## Abbrev [8] 0x1a7:0xc DW_TAG_array_type
	.long	435                             ## DW_AT_type
	.byte	9                               ## Abbrev [9] 0x1ac:0x6 DW_TAG_subrange_type
	.long	416                             ## DW_AT_type
	.byte	4                               ## DW_AT_count
	.byte	0                               ## End Of Children Mark
	.byte	10                              ## Abbrev [10] 0x1b3:0x5 DW_TAG_const_type
	.long	440                             ## DW_AT_type
	.byte	11                              ## Abbrev [11] 0x1b8:0x7 DW_TAG_base_type
	.long	188                             ## DW_AT_name
	.byte	5                               ## DW_AT_encoding
	.byte	4                               ## DW_AT_byte_size
	.byte	13                              ## Abbrev [13] 0x1bf:0x11 DW_TAG_variable
	.long	464                             ## DW_AT_type
	.byte	1                               ## DW_AT_decl_file
	.byte	246                             ## DW_AT_decl_line
	.byte	9                               ## DW_AT_location
	.byte	3
	.quad	L_.str
	.byte	8                               ## Abbrev [8] 0x1d0:0xc DW_TAG_array_type
	.long	409                             ## DW_AT_type
	.byte	9                               ## Abbrev [9] 0x1d5:0x6 DW_TAG_subrange_type
	.long	416                             ## DW_AT_type
	.byte	10                              ## DW_AT_count
	.byte	0                               ## End Of Children Mark
	.byte	13                              ## Abbrev [13] 0x1dc:0x11 DW_TAG_variable
	.long	493                             ## DW_AT_type
	.byte	1                               ## DW_AT_decl_file
	.byte	254                             ## DW_AT_decl_line
	.byte	9                               ## DW_AT_location
	.byte	3
	.quad	L_.str.1
	.byte	8                               ## Abbrev [8] 0x1ed:0xc DW_TAG_array_type
	.long	409                             ## DW_AT_type
	.byte	9                               ## Abbrev [9] 0x1f2:0x6 DW_TAG_subrange_type
	.long	416                             ## DW_AT_type
	.byte	24                              ## DW_AT_count
	.byte	0                               ## End Of Children Mark
	.byte	13                              ## Abbrev [13] 0x1f9:0x11 DW_TAG_variable
	.long	522                             ## DW_AT_type
	.byte	1                               ## DW_AT_decl_file
	.byte	254                             ## DW_AT_decl_line
	.byte	9                               ## DW_AT_location
	.byte	3
	.quad	L_.str.2
	.byte	8                               ## Abbrev [8] 0x20a:0xc DW_TAG_array_type
	.long	409                             ## DW_AT_type
	.byte	9                               ## Abbrev [9] 0x20f:0x6 DW_TAG_subrange_type
	.long	416                             ## DW_AT_type
	.byte	5                               ## DW_AT_count
	.byte	0                               ## End Of Children Mark
	.byte	14                              ## Abbrev [14] 0x216:0x12 DW_TAG_variable
	.long	552                             ## DW_AT_type
	.byte	1                               ## DW_AT_decl_file
	.short	277                             ## DW_AT_decl_line
	.byte	9                               ## DW_AT_location
	.byte	3
	.quad	L_.str.3
	.byte	8                               ## Abbrev [8] 0x228:0xc DW_TAG_array_type
	.long	409                             ## DW_AT_type
	.byte	9                               ## Abbrev [9] 0x22d:0x6 DW_TAG_subrange_type
	.long	416                             ## DW_AT_type
	.byte	20                              ## DW_AT_count
	.byte	0                               ## End Of Children Mark
	.byte	15                              ## Abbrev [15] 0x234:0xc3 DW_TAG_subprogram
	.quad	Lfunc_begin5                    ## DW_AT_low_pc
.set Lset12, Lfunc_end5-Lfunc_begin5    ## DW_AT_high_pc
	.long	Lset12
	.byte	1                               ## DW_AT_frame_base
	.byte	86
	.long	541                             ## DW_AT_name
	.byte	1                               ## DW_AT_decl_file
	.byte	75                              ## DW_AT_decl_line
                                        ## DW_AT_prototyped
	.long	440                             ## DW_AT_type
	.byte	3                               ## Abbrev [3] 0x24d:0x15 DW_TAG_variable
	.long	192                             ## DW_AT_name
	.long	759                             ## DW_AT_type
	.byte	1                               ## DW_AT_decl_file
	.byte	77                              ## DW_AT_decl_line
	.byte	9                               ## DW_AT_location
	.byte	3
	.quad	_choice.args
	.byte	3                               ## Abbrev [3] 0x262:0x15 DW_TAG_variable
	.long	197                             ## DW_AT_name
	.long	772                             ## DW_AT_type
	.byte	1                               ## DW_AT_decl_file
	.byte	79                              ## DW_AT_decl_line
	.byte	9                               ## DW_AT_location
	.byte	3
	.quad	_choice.bootargs
	.byte	16                              ## Abbrev [16] 0x277:0xe DW_TAG_formal_parameter
	.byte	2                               ## DW_AT_location
	.byte	145
	.byte	96
	.long	879                             ## DW_AT_name
	.byte	1                               ## DW_AT_decl_file
	.byte	75                              ## DW_AT_decl_line
	.long	2709                            ## DW_AT_type
	.byte	16                              ## Abbrev [16] 0x285:0xe DW_TAG_formal_parameter
	.byte	2                               ## DW_AT_location
	.byte	145
	.byte	92
	.long	884                             ## DW_AT_name
	.byte	1                               ## DW_AT_decl_file
	.byte	75                              ## DW_AT_decl_line
	.long	440                             ## DW_AT_type
	.byte	4                               ## Abbrev [4] 0x293:0xe DW_TAG_variable
	.byte	2                               ## DW_AT_location
	.byte	145
	.byte	112
	.long	894                             ## DW_AT_name
	.byte	1                               ## DW_AT_decl_file
	.byte	78                              ## DW_AT_decl_line
	.long	1607                            ## DW_AT_type
	.byte	5                               ## Abbrev [5] 0x2a1:0x55 DW_TAG_lexical_block
	.quad	Ltmp54                          ## DW_AT_low_pc
.set Lset13, Ltmp61-Ltmp54              ## DW_AT_high_pc
	.long	Lset13
	.byte	4                               ## Abbrev [4] 0x2ae:0xe DW_TAG_variable
	.byte	2                               ## DW_AT_location
	.byte	145
	.byte	80
	.long	608                             ## DW_AT_name
	.byte	1                               ## DW_AT_decl_file
	.byte	81                              ## DW_AT_decl_line
	.long	2709                            ## DW_AT_type
	.byte	5                               ## Abbrev [5] 0x2bc:0x39 DW_TAG_lexical_block
	.quad	Ltmp57                          ## DW_AT_low_pc
.set Lset14, Ltmp60-Ltmp57              ## DW_AT_high_pc
	.long	Lset14
	.byte	4                               ## Abbrev [4] 0x2c9:0xe DW_TAG_variable
	.byte	2                               ## DW_AT_location
	.byte	145
	.byte	72
	.long	805                             ## DW_AT_name
	.byte	1                               ## DW_AT_decl_file
	.byte	82                              ## DW_AT_decl_line
	.long	2709                            ## DW_AT_type
	.byte	4                               ## Abbrev [4] 0x2d7:0xe DW_TAG_variable
	.byte	2                               ## DW_AT_location
	.byte	145
	.byte	64
	.long	614                             ## DW_AT_name
	.byte	1                               ## DW_AT_decl_file
	.byte	82                              ## DW_AT_decl_line
	.long	2709                            ## DW_AT_type
	.byte	4                               ## Abbrev [4] 0x2e5:0xf DW_TAG_variable
	.byte	3                               ## DW_AT_location
	.byte	145
	.ascii	"\274\177"
	.long	612                             ## DW_AT_name
	.byte	1                               ## DW_AT_decl_file
	.byte	85                              ## DW_AT_decl_line
	.long	440                             ## DW_AT_type
	.byte	0                               ## End Of Children Mark
	.byte	0                               ## End Of Children Mark
	.byte	0                               ## End Of Children Mark
	.byte	8                               ## Abbrev [8] 0x2f7:0xd DW_TAG_array_type
	.long	409                             ## DW_AT_type
	.byte	17                              ## Abbrev [17] 0x2fc:0x7 DW_TAG_subrange_type
	.long	416                             ## DW_AT_type
	.short	1024                            ## DW_AT_count
	.byte	0                               ## End Of Children Mark
	.byte	8                               ## Abbrev [8] 0x304:0xc DW_TAG_array_type
	.long	404                             ## DW_AT_type
	.byte	9                               ## Abbrev [9] 0x309:0x6 DW_TAG_subrange_type
	.long	416                             ## DW_AT_type
	.byte	14                              ## DW_AT_count
	.byte	0                               ## End Of Children Mark
	.byte	3                               ## Abbrev [3] 0x310:0x15 DW_TAG_variable
	.long	206                             ## DW_AT_name
	.long	440                             ## DW_AT_type
	.byte	1                               ## DW_AT_decl_file
	.byte	20                              ## DW_AT_decl_line
	.byte	9                               ## DW_AT_location
	.byte	3
	.quad	_helpers
	.byte	18                              ## Abbrev [18] 0x325:0x171 DW_TAG_subprogram
	.quad	Lfunc_begin6                    ## DW_AT_low_pc
.set Lset15, Lfunc_end6-Lfunc_begin6    ## DW_AT_high_pc
	.long	Lset15
	.byte	1                               ## DW_AT_frame_base
	.byte	86
	.long	548                             ## DW_AT_name
	.byte	1                               ## DW_AT_decl_file
	.byte	102                             ## DW_AT_decl_line
                                        ## DW_AT_prototyped
	.byte	3                               ## Abbrev [3] 0x33a:0x15 DW_TAG_variable
	.long	214                             ## DW_AT_name
	.long	1174                            ## DW_AT_type
	.byte	1                               ## DW_AT_decl_file
	.byte	104                             ## DW_AT_decl_line
	.byte	9                               ## DW_AT_location
	.byte	3
	.quad	_warm.text
	.byte	3                               ## Abbrev [3] 0x34f:0x15 DW_TAG_variable
	.long	219                             ## DW_AT_name
	.long	1174                            ## DW_AT_type
	.byte	1                               ## DW_AT_decl_file
	.byte	104                             ## DW_AT_decl_line
	.byte	9                               ## DW_AT_location
	.byte	3
	.quad	_warm.data
	.byte	16                              ## Abbrev [16] 0x364:0xe DW_TAG_formal_parameter
	.byte	2                               ## DW_AT_location
	.byte	145
	.byte	76
	.long	899                             ## DW_AT_name
	.byte	1                               ## DW_AT_decl_file
	.byte	102                             ## DW_AT_decl_line
	.long	440                             ## DW_AT_type
	.byte	16                              ## Abbrev [16] 0x372:0xe DW_TAG_formal_parameter
	.byte	2                               ## DW_AT_location
	.byte	145
	.byte	72
	.long	905                             ## DW_AT_name
	.byte	1                               ## DW_AT_decl_file
	.byte	102                             ## DW_AT_decl_line
	.long	440                             ## DW_AT_type
	.byte	16                              ## Abbrev [16] 0x380:0xe DW_TAG_formal_parameter
	.byte	2                               ## DW_AT_location
	.byte	145
	.byte	68
	.long	911                             ## DW_AT_name
	.byte	1                               ## DW_AT_decl_file
	.byte	102                             ## DW_AT_decl_line
	.long	440                             ## DW_AT_type
	.byte	4                               ## Abbrev [4] 0x38e:0xf DW_TAG_variable
	.byte	3                               ## DW_AT_location
	.byte	145
	.ascii	"\270\177"
	.long	916                             ## DW_AT_name
	.byte	1                               ## DW_AT_decl_file
	.byte	105                             ## DW_AT_decl_line
	.long	1564                            ## DW_AT_type
	.byte	4                               ## Abbrev [4] 0x39d:0xf DW_TAG_variable
	.byte	3                               ## DW_AT_location
	.byte	145
	.ascii	"\260\177"
	.long	919                             ## DW_AT_name
	.byte	1                               ## DW_AT_decl_file
	.byte	105                             ## DW_AT_decl_line
	.long	1564                            ## DW_AT_type
	.byte	4                               ## Abbrev [4] 0x3ac:0xf DW_TAG_variable
	.byte	3                               ## DW_AT_location
	.byte	145
	.ascii	"\250\177"
	.long	612                             ## DW_AT_name
	.byte	1                               ## DW_AT_decl_file
	.byte	106                             ## DW_AT_decl_line
	.long	1564                            ## DW_AT_type
	.byte	4                               ## Abbrev [4] 0x3bb:0xf DW_TAG_variable
	.byte	3                               ## DW_AT_location
	.byte	145
	.ascii	"\244\177"
	.long	924                             ## DW_AT_name
	.byte	1                               ## DW_AT_decl_file
	.byte	107                             ## DW_AT_decl_line
	.long	440                             ## DW_AT_type
	.byte	5                               ## Abbrev [5] 0x3ca:0xcb DW_TAG_lexical_block
	.quad	Ltmp64                          ## DW_AT_low_pc
.set Lset16, Ltmp101-Ltmp64             ## DW_AT_high_pc
	.long	Lset16
	.byte	4                               ## Abbrev [4] 0x3d7:0xf DW_TAG_variable
	.byte	3                               ## DW_AT_location
	.byte	145
	.ascii	"\230\177"
	.long	608                             ## DW_AT_name
	.byte	1                               ## DW_AT_decl_file
	.byte	108                             ## DW_AT_decl_line
	.long	2912                            ## DW_AT_type
	.byte	4                               ## Abbrev [4] 0x3e6:0xf DW_TAG_variable
	.byte	3                               ## DW_AT_location
	.byte	145
	.ascii	"\220\177"
	.long	929                             ## DW_AT_name
	.byte	1                               ## DW_AT_decl_file
	.byte	108                             ## DW_AT_decl_line
	.long	2912                            ## DW_AT_type
	.byte	5                               ## Abbrev [5] 0x3f5:0x9f DW_TAG_lexical_block
	.quad	Ltmp67                          ## DW_AT_low_pc
.set Lset17, Ltmp100-Ltmp67             ## DW_AT_high_pc
	.long	Lset17
	.byte	4                               ## Abbrev [4] 0x402:0xf DW_TAG_variable
	.byte	3                               ## DW_AT_location
	.byte	145
	.ascii	"\210\177"
	.long	933                             ## DW_AT_name
	.byte	1                               ## DW_AT_decl_file
	.byte	109                             ## DW_AT_decl_line
	.long	2912                            ## DW_AT_type
	.byte	4                               ## Abbrev [4] 0x411:0xe DW_TAG_variable
	.byte	2                               ## DW_AT_location
	.byte	145
	.byte	96
	.long	938                             ## DW_AT_name
	.byte	1                               ## DW_AT_decl_file
	.byte	132                             ## DW_AT_decl_line
	.long	2893                            ## DW_AT_type
	.byte	4                               ## Abbrev [4] 0x41f:0xe DW_TAG_variable
	.byte	2                               ## DW_AT_location
	.byte	145
	.byte	80
	.long	940                             ## DW_AT_name
	.byte	1                               ## DW_AT_decl_file
	.byte	136                             ## DW_AT_decl_line
	.long	2917                            ## DW_AT_type
	.byte	5                               ## Abbrev [5] 0x42d:0x1d DW_TAG_lexical_block
	.quad	Ltmp71                          ## DW_AT_low_pc
.set Lset18, Ltmp75-Ltmp71              ## DW_AT_high_pc
	.long	Lset18
	.byte	4                               ## Abbrev [4] 0x43a:0xf DW_TAG_variable
	.byte	3                               ## DW_AT_location
	.byte	145
	.ascii	"\204\177"
	.long	653                             ## DW_AT_name
	.byte	1                               ## DW_AT_decl_file
	.byte	117                             ## DW_AT_decl_line
	.long	440                             ## DW_AT_type
	.byte	0                               ## End Of Children Mark
	.byte	5                               ## Abbrev [5] 0x44a:0x1d DW_TAG_lexical_block
	.quad	Ltmp83                          ## DW_AT_low_pc
.set Lset19, Ltmp92-Ltmp83              ## DW_AT_high_pc
	.long	Lset19
	.byte	4                               ## Abbrev [4] 0x457:0xf DW_TAG_variable
	.byte	3                               ## DW_AT_location
	.byte	145
	.ascii	"\200\177"
	.long	653                             ## DW_AT_name
	.byte	1                               ## DW_AT_decl_file
	.byte	133                             ## DW_AT_decl_line
	.long	440                             ## DW_AT_type
	.byte	0                               ## End Of Children Mark
	.byte	5                               ## Abbrev [5] 0x467:0x2c DW_TAG_lexical_block
	.quad	Ltmp94                          ## DW_AT_low_pc
.set Lset20, Ltmp99-Ltmp94              ## DW_AT_high_pc
	.long	Lset20
	.byte	4                               ## Abbrev [4] 0x474:0xf DW_TAG_variable
	.byte	3                               ## DW_AT_location
	.byte	145
	.ascii	"\370~"
	.long	1014                            ## DW_AT_name
	.byte	1                               ## DW_AT_decl_file
	.byte	139                             ## DW_AT_decl_line
	.long	1564                            ## DW_AT_type
	.byte	4                               ## Abbrev [4] 0x483:0xf DW_TAG_variable
	.byte	3                               ## DW_AT_location
	.byte	145
	.ascii	"\360~"
	.long	1017                            ## DW_AT_name
	.byte	1                               ## DW_AT_decl_file
	.byte	139                             ## DW_AT_decl_line
	.long	1564                            ## DW_AT_type
	.byte	0                               ## End Of Children Mark
	.byte	0                               ## End Of Children Mark
	.byte	0                               ## End Of Children Mark
	.byte	0                               ## End Of Children Mark
	.byte	8                               ## Abbrev [8] 0x496:0xf DW_TAG_array_type
	.long	409                             ## DW_AT_type
	.byte	19                              ## Abbrev [19] 0x49b:0x9 DW_TAG_subrange_type
	.long	416                             ## DW_AT_type
	.long	65536                           ## DW_AT_count
	.byte	0                               ## End Of Children Mark
	.byte	13                              ## Abbrev [13] 0x4a5:0x11 DW_TAG_variable
	.long	552                             ## DW_AT_type
	.byte	1                               ## DW_AT_decl_file
	.byte	105                             ## DW_AT_decl_line
	.byte	9                               ## DW_AT_location
	.byte	3
	.quad	L_.str.4
	.byte	13                              ## Abbrev [13] 0x4b6:0x11 DW_TAG_variable
	.long	1223                            ## DW_AT_type
	.byte	1                               ## DW_AT_decl_file
	.byte	114                             ## DW_AT_decl_line
	.byte	9                               ## DW_AT_location
	.byte	3
	.quad	L_.str.5
	.byte	8                               ## Abbrev [8] 0x4c7:0xc DW_TAG_array_type
	.long	409                             ## DW_AT_type
	.byte	9                               ## Abbrev [9] 0x4cc:0x6 DW_TAG_subrange_type
	.long	416                             ## DW_AT_type
	.byte	23                              ## DW_AT_count
	.byte	0                               ## End Of Children Mark
	.byte	13                              ## Abbrev [13] 0x4d3:0x11 DW_TAG_variable
	.long	1252                            ## DW_AT_type
	.byte	1                               ## DW_AT_decl_file
	.byte	117                             ## DW_AT_decl_line
	.byte	9                               ## DW_AT_location
	.byte	3
	.quad	L_.str.6
	.byte	8                               ## Abbrev [8] 0x4e4:0xc DW_TAG_array_type
	.long	409                             ## DW_AT_type
	.byte	9                               ## Abbrev [9] 0x4e9:0x6 DW_TAG_subrange_type
	.long	416                             ## DW_AT_type
	.byte	35                              ## DW_AT_count
	.byte	0                               ## End Of Children Mark
	.byte	13                              ## Abbrev [13] 0x4f0:0x11 DW_TAG_variable
	.long	1281                            ## DW_AT_type
	.byte	1                               ## DW_AT_decl_file
	.byte	69                              ## DW_AT_decl_line
	.byte	9                               ## DW_AT_location
	.byte	3
	.quad	L_.str.7
	.byte	8                               ## Abbrev [8] 0x501:0xc DW_TAG_array_type
	.long	409                             ## DW_AT_type
	.byte	9                               ## Abbrev [9] 0x506:0x6 DW_TAG_subrange_type
	.long	416                             ## DW_AT_type
	.byte	65                              ## DW_AT_count
	.byte	0                               ## End Of Children Mark
	.byte	15                              ## Abbrev [15] 0x50d:0x4b DW_TAG_subprogram
	.quad	Lfunc_begin10                   ## DW_AT_low_pc
.set Lset21, Lfunc_end10-Lfunc_begin10  ## DW_AT_high_pc
	.long	Lset21
	.byte	1                               ## DW_AT_frame_base
	.byte	86
	.long	568                             ## DW_AT_name
	.byte	1                               ## DW_AT_decl_file
	.byte	146                             ## DW_AT_decl_line
                                        ## DW_AT_prototyped
	.long	2709                            ## DW_AT_type
	.byte	3                               ## Abbrev [3] 0x526:0x15 DW_TAG_variable
	.long	224                             ## DW_AT_name
	.long	1368                            ## DW_AT_type
	.byte	1                               ## DW_AT_decl_file
	.byte	148                             ## DW_AT_decl_line
	.byte	9                               ## DW_AT_location
	.byte	3
	.quad	_cache.path
	.byte	16                              ## Abbrev [16] 0x53b:0xe DW_TAG_formal_parameter
	.byte	2                               ## DW_AT_location
	.byte	145
	.byte	124
	.long	612                             ## DW_AT_name
	.byte	1                               ## DW_AT_decl_file
	.byte	146                             ## DW_AT_decl_line
	.long	440                             ## DW_AT_type
	.byte	4                               ## Abbrev [4] 0x549:0xe DW_TAG_variable
	.byte	2                               ## DW_AT_location
	.byte	145
	.byte	112
	.long	929                             ## DW_AT_name
	.byte	1                               ## DW_AT_decl_file
	.byte	149                             ## DW_AT_decl_line
	.long	2912                            ## DW_AT_type
	.byte	0                               ## End Of Children Mark
	.byte	8                               ## Abbrev [8] 0x558:0xc DW_TAG_array_type
	.long	409                             ## DW_AT_type
	.byte	9                               ## Abbrev [9] 0x55d:0x6 DW_TAG_subrange_type
	.long	416                             ## DW_AT_type
	.byte	50                              ## DW_AT_count
	.byte	0                               ## End Of Children Mark
	.byte	13                              ## Abbrev [13] 0x564:0x11 DW_TAG_variable
	.long	1397                            ## DW_AT_type
	.byte	1                               ## DW_AT_decl_file
	.byte	212                             ## DW_AT_decl_line
	.byte	9                               ## DW_AT_location
	.byte	3
	.quad	L_.str.8
	.byte	8                               ## Abbrev [8] 0x575:0xc DW_TAG_array_type
	.long	409                             ## DW_AT_type
	.byte	9                               ## Abbrev [9] 0x57a:0x6 DW_TAG_subrange_type
	.long	416                             ## DW_AT_type
	.byte	28                              ## DW_AT_count
	.byte	0                               ## End Of Children Mark
	.byte	20                              ## Abbrev [20] 0x581:0x7f DW_TAG_enumeration_type
	.long	1536                            ## DW_AT_type
	.byte	4                               ## DW_AT_byte_size
	.byte	1                               ## DW_AT_decl_file
	.byte	24                              ## DW_AT_decl_line
	.byte	21                              ## Abbrev [21] 0x589:0x6 DW_TAG_enumerator
	.long	242                             ## DW_AT_name
	.byte	1                               ## DW_AT_const_value
	.byte	21                              ## Abbrev [21] 0x58f:0x6 DW_TAG_enumerator
	.long	251                             ## DW_AT_name
	.byte	2                               ## DW_AT_const_value
	.byte	21                              ## Abbrev [21] 0x595:0x6 DW_TAG_enumerator
	.long	260                             ## DW_AT_name
	.byte	3                               ## DW_AT_const_value
	.byte	21                              ## Abbrev [21] 0x59b:0x6 DW_TAG_enumerator
	.long	269                             ## DW_AT_name
	.byte	4                               ## DW_AT_const_value
	.byte	21                              ## Abbrev [21] 0x5a1:0x6 DW_TAG_enumerator
	.long	279                             ## DW_AT_name
	.byte	5                               ## DW_AT_const_value
	.byte	21                              ## Abbrev [21] 0x5a7:0x6 DW_TAG_enumerator
	.long	288                             ## DW_AT_name
	.byte	6                               ## DW_AT_const_value
	.byte	21                              ## Abbrev [21] 0x5ad:0x6 DW_TAG_enumerator
	.long	298                             ## DW_AT_name
	.byte	7                               ## DW_AT_const_value
	.byte	21                              ## Abbrev [21] 0x5b3:0x6 DW_TAG_enumerator
	.long	308                             ## DW_AT_name
	.byte	33                              ## DW_AT_const_value
	.byte	21                              ## Abbrev [21] 0x5b9:0x6 DW_TAG_enumerator
	.long	319                             ## DW_AT_name
	.byte	37                              ## DW_AT_const_value
	.byte	21                              ## Abbrev [21] 0x5bf:0x6 DW_TAG_enumerator
	.long	328                             ## DW_AT_name
	.byte	96                              ## DW_AT_const_value
	.byte	21                              ## Abbrev [21] 0x5c5:0x6 DW_TAG_enumerator
	.long	344                             ## DW_AT_name
	.byte	46                              ## DW_AT_const_value
	.byte	21                              ## Abbrev [21] 0x5cb:0x7 DW_TAG_enumerator
	.long	358                             ## DW_AT_name
	.ascii	"\231\001"                      ## DW_AT_const_value
	.byte	21                              ## Abbrev [21] 0x5d2:0x6 DW_TAG_enumerator
	.long	368                             ## DW_AT_name
	.byte	59                              ## DW_AT_const_value
	.byte	21                              ## Abbrev [21] 0x5d8:0x6 DW_TAG_enumerator
	.long	379                             ## DW_AT_name
	.byte	92                              ## DW_AT_const_value
	.byte	21                              ## Abbrev [21] 0x5de:0x6 DW_TAG_enumerator
	.long	389                             ## DW_AT_name
	.byte	116                             ## DW_AT_const_value
	.byte	21                              ## Abbrev [21] 0x5e4:0x6 DW_TAG_enumerator
	.long	406                             ## DW_AT_name
	.byte	93                              ## DW_AT_const_value
	.byte	21                              ## Abbrev [21] 0x5ea:0x7 DW_TAG_enumerator
	.long	417                             ## DW_AT_name
	.ascii	"\222\002"                      ## DW_AT_const_value
	.byte	21                              ## Abbrev [21] 0x5f1:0x7 DW_TAG_enumerator
	.long	434                             ## DW_AT_name
	.ascii	"\352\002"                      ## DW_AT_const_value
	.byte	21                              ## Abbrev [21] 0x5f8:0x7 DW_TAG_enumerator
	.long	445                             ## DW_AT_name
	.ascii	"\353\002"                      ## DW_AT_const_value
	.byte	0                               ## End Of Children Mark
	.byte	11                              ## Abbrev [11] 0x600:0x7 DW_TAG_base_type
	.long	229                             ## DW_AT_name
	.byte	7                               ## DW_AT_encoding
	.byte	4                               ## DW_AT_byte_size
	.byte	20                              ## Abbrev [20] 0x607:0x15 DW_TAG_enumeration_type
	.long	440                             ## DW_AT_type
	.byte	4                               ## DW_AT_byte_size
	.byte	1                               ## DW_AT_decl_file
	.byte	101                             ## DW_AT_decl_line
	.byte	22                              ## Abbrev [22] 0x60f:0x6 DW_TAG_enumerator
	.long	456                             ## DW_AT_name
	.byte	127                             ## DW_AT_const_value
	.byte	22                              ## Abbrev [22] 0x615:0x6 DW_TAG_enumerator
	.long	463                             ## DW_AT_name
	.byte	2                               ## DW_AT_const_value
	.byte	0                               ## End Of Children Mark
	.byte	11                              ## Abbrev [11] 0x61c:0x7 DW_TAG_base_type
	.long	469                             ## DW_AT_name
	.byte	5                               ## DW_AT_encoding
	.byte	8                               ## DW_AT_byte_size
	.byte	23                              ## Abbrev [23] 0x623:0x1 DW_TAG_pointer_type
	.byte	24                              ## Abbrev [24] 0x624:0x5 DW_TAG_pointer_type
	.long	1577                            ## DW_AT_type
	.byte	25                              ## Abbrev [25] 0x629:0x7 DW_TAG_subroutine_type
                                        ## DW_AT_prototyped
	.byte	26                              ## Abbrev [26] 0x62a:0x5 DW_TAG_formal_parameter
	.long	440                             ## DW_AT_type
	.byte	0                               ## End Of Children Mark
	.byte	27                              ## Abbrev [27] 0x630:0xb DW_TAG_typedef
	.long	1595                            ## DW_AT_type
	.long	474                             ## DW_AT_name
	.byte	2                               ## DW_AT_decl_file
	.byte	34                              ## DW_AT_decl_line
	.byte	11                              ## Abbrev [11] 0x63b:0x7 DW_TAG_base_type
	.long	484                             ## DW_AT_name
	.byte	7                               ## DW_AT_encoding
	.byte	8                               ## DW_AT_byte_size
	.byte	24                              ## Abbrev [24] 0x642:0x5 DW_TAG_pointer_type
	.long	440                             ## DW_AT_type
	.byte	27                              ## Abbrev [27] 0x647:0xb DW_TAG_typedef
	.long	1595                            ## DW_AT_type
	.long	498                             ## DW_AT_name
	.byte	3                               ## DW_AT_decl_file
	.byte	18                              ## DW_AT_decl_line
	.byte	28                              ## Abbrev [28] 0x652:0x60 DW_TAG_subprogram
	.quad	Lfunc_begin0                    ## DW_AT_low_pc
.set Lset22, Lfunc_end0-Lfunc_begin0    ## DW_AT_high_pc
	.long	Lset22
	.byte	1                               ## DW_AT_frame_base
	.byte	86
	.long	505                             ## DW_AT_name
	.byte	1                               ## DW_AT_decl_file
	.byte	218                             ## DW_AT_decl_line
                                        ## DW_AT_prototyped
	.long	1571                            ## DW_AT_type
                                        ## DW_AT_external
	.byte	16                              ## Abbrev [16] 0x66b:0xe DW_TAG_formal_parameter
	.byte	2                               ## DW_AT_location
	.byte	145
	.byte	120
	.long	608                             ## DW_AT_name
	.byte	1                               ## DW_AT_decl_file
	.byte	218                             ## DW_AT_decl_line
	.long	1571                            ## DW_AT_type
	.byte	16                              ## Abbrev [16] 0x679:0xe DW_TAG_formal_parameter
	.byte	2                               ## DW_AT_location
	.byte	145
	.byte	116
	.long	610                             ## DW_AT_name
	.byte	1                               ## DW_AT_decl_file
	.byte	218                             ## DW_AT_decl_line
	.long	440                             ## DW_AT_type
	.byte	16                              ## Abbrev [16] 0x687:0xe DW_TAG_formal_parameter
	.byte	2                               ## DW_AT_location
	.byte	145
	.byte	104
	.long	612                             ## DW_AT_name
	.byte	1                               ## DW_AT_decl_file
	.byte	218                             ## DW_AT_decl_line
	.long	1595                            ## DW_AT_type
	.byte	5                               ## Abbrev [5] 0x695:0x1c DW_TAG_lexical_block
	.quad	Ltmp0                           ## DW_AT_low_pc
.set Lset23, Ltmp4-Ltmp0                ## DW_AT_high_pc
	.long	Lset23
	.byte	4                               ## Abbrev [4] 0x6a2:0xe DW_TAG_variable
	.byte	2                               ## DW_AT_location
	.byte	145
	.byte	96
	.long	614                             ## DW_AT_name
	.byte	1                               ## DW_AT_decl_file
	.byte	220                             ## DW_AT_decl_line
	.long	2714                            ## DW_AT_type
	.byte	0                               ## End Of Children Mark
	.byte	0                               ## End Of Children Mark
	.byte	15                              ## Abbrev [15] 0x6b2:0xb6 DW_TAG_subprogram
	.quad	Lfunc_begin2                    ## DW_AT_low_pc
.set Lset24, Lfunc_end2-Lfunc_begin2    ## DW_AT_high_pc
	.long	Lset24
	.byte	1                               ## DW_AT_frame_base
	.byte	86
	.long	518                             ## DW_AT_name
	.byte	1                               ## DW_AT_decl_file
	.byte	29                              ## DW_AT_decl_line
                                        ## DW_AT_prototyped
	.long	1564                            ## DW_AT_type
	.byte	16                              ## Abbrev [16] 0x6cb:0xe DW_TAG_formal_parameter
	.byte	2                               ## DW_AT_location
	.byte	145
	.byte	120
	.long	798                             ## DW_AT_name
	.byte	1                               ## DW_AT_decl_file
	.byte	29                              ## DW_AT_decl_line
	.long	1564                            ## DW_AT_type
	.byte	16                              ## Abbrev [16] 0x6d9:0xe DW_TAG_formal_parameter
	.byte	2                               ## DW_AT_location
	.byte	145
	.byte	112
	.long	805                             ## DW_AT_name
	.byte	1                               ## DW_AT_decl_file
	.byte	29                              ## DW_AT_decl_line
	.long	1564                            ## DW_AT_type
	.byte	16                              ## Abbrev [16] 0x6e7:0xe DW_TAG_formal_parameter
	.byte	2                               ## DW_AT_location
	.byte	145
	.byte	104
	.long	807                             ## DW_AT_name
	.byte	1                               ## DW_AT_decl_file
	.byte	29                              ## DW_AT_decl_line
	.long	1564                            ## DW_AT_type
	.byte	16                              ## Abbrev [16] 0x6f5:0xe DW_TAG_formal_parameter
	.byte	2                               ## DW_AT_location
	.byte	145
	.byte	96
	.long	610                             ## DW_AT_name
	.byte	1                               ## DW_AT_decl_file
	.byte	29                              ## DW_AT_decl_line
	.long	1564                            ## DW_AT_type
	.byte	16                              ## Abbrev [16] 0x703:0xe DW_TAG_formal_parameter
	.byte	2                               ## DW_AT_location
	.byte	145
	.byte	88
	.long	809                             ## DW_AT_name
	.byte	1                               ## DW_AT_decl_file
	.byte	29                              ## DW_AT_decl_line
	.long	1564                            ## DW_AT_type
	.byte	16                              ## Abbrev [16] 0x711:0xe DW_TAG_formal_parameter
	.byte	2                               ## DW_AT_location
	.byte	145
	.byte	80
	.long	655                             ## DW_AT_name
	.byte	1                               ## DW_AT_decl_file
	.byte	29                              ## DW_AT_decl_line
	.long	1564                            ## DW_AT_type
	.byte	16                              ## Abbrev [16] 0x71f:0xe DW_TAG_formal_parameter
	.byte	2                               ## DW_AT_location
	.byte	145
	.byte	16
	.long	811                             ## DW_AT_name
	.byte	1                               ## DW_AT_decl_file
	.byte	29                              ## DW_AT_decl_line
	.long	1564                            ## DW_AT_type
	.byte	4                               ## Abbrev [4] 0x72d:0xe DW_TAG_variable
	.byte	2                               ## DW_AT_location
	.byte	145
	.byte	72
	.long	813                             ## DW_AT_name
	.byte	1                               ## DW_AT_decl_file
	.byte	31                              ## DW_AT_decl_line
	.long	1564                            ## DW_AT_type
	.byte	4                               ## Abbrev [4] 0x73b:0xe DW_TAG_variable
	.byte	2                               ## DW_AT_location
	.byte	145
	.byte	64
	.long	817                             ## DW_AT_name
	.byte	1                               ## DW_AT_decl_file
	.byte	31                              ## DW_AT_decl_line
	.long	1564                            ## DW_AT_type
	.byte	4                               ## Abbrev [4] 0x749:0xf DW_TAG_variable
	.byte	3                               ## DW_AT_location
	.byte	145
	.ascii	"\270\177"
	.long	820                             ## DW_AT_name
	.byte	1                               ## DW_AT_decl_file
	.byte	31                              ## DW_AT_decl_line
	.long	1564                            ## DW_AT_type
	.byte	4                               ## Abbrev [4] 0x758:0xf DW_TAG_variable
	.byte	3                               ## DW_AT_location
	.byte	145
	.ascii	"\267\177"
	.long	823                             ## DW_AT_name
	.byte	1                               ## DW_AT_decl_file
	.byte	32                              ## DW_AT_decl_line
	.long	2905                            ## DW_AT_type
	.byte	0                               ## End Of Children Mark
	.byte	18                              ## Abbrev [18] 0x768:0x40 DW_TAG_subprogram
	.quad	Lfunc_begin3                    ## DW_AT_low_pc
.set Lset25, Lfunc_end3-Lfunc_begin3    ## DW_AT_high_pc
	.long	Lset25
	.byte	1                               ## DW_AT_frame_base
	.byte	86
	.long	523                             ## DW_AT_name
	.byte	1                               ## DW_AT_decl_file
	.byte	54                              ## DW_AT_decl_line
                                        ## DW_AT_prototyped
	.byte	16                              ## Abbrev [16] 0x77d:0xe DW_TAG_formal_parameter
	.byte	2                               ## DW_AT_location
	.byte	145
	.byte	120
	.long	844                             ## DW_AT_name
	.byte	1                               ## DW_AT_decl_file
	.byte	54                              ## DW_AT_decl_line
	.long	1571                            ## DW_AT_type
	.byte	5                               ## Abbrev [5] 0x78b:0x1c DW_TAG_lexical_block
	.quad	Ltmp44                          ## DW_AT_low_pc
.set Lset26, Ltmp49-Ltmp44              ## DW_AT_high_pc
	.long	Lset26
	.byte	4                               ## Abbrev [4] 0x798:0xe DW_TAG_variable
	.byte	2                               ## DW_AT_location
	.byte	145
	.byte	116
	.long	848                             ## DW_AT_name
	.byte	1                               ## DW_AT_decl_file
	.byte	56                              ## DW_AT_decl_line
	.long	440                             ## DW_AT_type
	.byte	0                               ## End Of Children Mark
	.byte	0                               ## End Of Children Mark
	.byte	18                              ## Abbrev [18] 0x7a8:0x75 DW_TAG_subprogram
	.quad	Lfunc_begin4                    ## DW_AT_low_pc
.set Lset27, Lfunc_end4-Lfunc_begin4    ## DW_AT_high_pc
	.long	Lset27
	.byte	1                               ## DW_AT_frame_base
	.byte	86
	.long	534                             ## DW_AT_name
	.byte	1                               ## DW_AT_decl_file
	.byte	48                              ## DW_AT_decl_line
                                        ## DW_AT_prototyped
	.byte	16                              ## Abbrev [16] 0x7bd:0xe DW_TAG_formal_parameter
	.byte	2                               ## DW_AT_location
	.byte	145
	.byte	92
	.long	848                             ## DW_AT_name
	.byte	1                               ## DW_AT_decl_file
	.byte	48                              ## DW_AT_decl_line
	.long	440                             ## DW_AT_type
	.byte	16                              ## Abbrev [16] 0x7cb:0xe DW_TAG_formal_parameter
	.byte	2                               ## DW_AT_location
	.byte	145
	.byte	80
	.long	844                             ## DW_AT_name
	.byte	1                               ## DW_AT_decl_file
	.byte	48                              ## DW_AT_decl_line
	.long	1571                            ## DW_AT_type
	.byte	4                               ## Abbrev [4] 0x7d9:0xe DW_TAG_variable
	.byte	2                               ## DW_AT_location
	.byte	145
	.byte	96
	.long	852                             ## DW_AT_name
	.byte	1                               ## DW_AT_decl_file
	.byte	50                              ## DW_AT_decl_line
	.long	2023                            ## DW_AT_type
	.byte	29                              ## Abbrev [29] 0x7e7:0x35 DW_TAG_structure_type
	.byte	24                              ## DW_AT_byte_size
	.byte	1                               ## DW_AT_decl_file
	.byte	50                              ## DW_AT_decl_line
	.byte	30                              ## Abbrev [30] 0x7eb:0xc DW_TAG_member
	.long	855                             ## DW_AT_name
	.long	1571                            ## DW_AT_type
	.byte	1                               ## DW_AT_decl_file
	.byte	50                              ## DW_AT_decl_line
	.byte	0                               ## DW_AT_data_member_location
	.byte	30                              ## Abbrev [30] 0x7f7:0xc DW_TAG_member
	.long	863                             ## DW_AT_name
	.long	1571                            ## DW_AT_type
	.byte	1                               ## DW_AT_decl_file
	.byte	50                              ## DW_AT_decl_line
	.byte	8                               ## DW_AT_data_member_location
	.byte	30                              ## Abbrev [30] 0x803:0xc DW_TAG_member
	.long	874                             ## DW_AT_name
	.long	2860                            ## DW_AT_type
	.byte	1                               ## DW_AT_decl_file
	.byte	50                              ## DW_AT_decl_line
	.byte	16                              ## DW_AT_data_member_location
	.byte	30                              ## Abbrev [30] 0x80f:0xc DW_TAG_member
	.long	616                             ## DW_AT_name
	.long	440                             ## DW_AT_type
	.byte	1                               ## DW_AT_decl_file
	.byte	50                              ## DW_AT_decl_line
	.byte	20                              ## DW_AT_data_member_location
	.byte	0                               ## End Of Children Mark
	.byte	0                               ## End Of Children Mark
	.byte	15                              ## Abbrev [15] 0x81d:0x44 DW_TAG_subprogram
	.quad	Lfunc_begin7                    ## DW_AT_low_pc
.set Lset28, Lfunc_end7-Lfunc_begin7    ## DW_AT_high_pc
	.long	Lset28
	.byte	1                               ## DW_AT_frame_base
	.byte	86
	.long	553                             ## DW_AT_name
	.byte	1                               ## DW_AT_decl_file
	.byte	39                              ## DW_AT_decl_line
                                        ## DW_AT_prototyped
	.long	1564                            ## DW_AT_type
	.byte	4                               ## Abbrev [4] 0x836:0xe DW_TAG_variable
	.byte	2                               ## DW_AT_location
	.byte	145
	.byte	120
	.long	783                             ## DW_AT_name
	.byte	1                               ## DW_AT_decl_file
	.byte	41                              ## DW_AT_decl_line
	.long	1564                            ## DW_AT_type
	.byte	4                               ## Abbrev [4] 0x844:0xe DW_TAG_variable
	.byte	2                               ## DW_AT_location
	.byte	145
	.byte	112
	.long	1022                            ## DW_AT_name
	.byte	1                               ## DW_AT_decl_file
	.byte	41                              ## DW_AT_decl_line
	.long	1564                            ## DW_AT_type
	.byte	4                               ## Abbrev [4] 0x852:0xe DW_TAG_variable
	.byte	2                               ## DW_AT_location
	.byte	145
	.byte	111
	.long	823                             ## DW_AT_name
	.byte	1                               ## DW_AT_decl_file
	.byte	42                              ## DW_AT_decl_line
	.long	2905                            ## DW_AT_type
	.byte	0                               ## End Of Children Mark
	.byte	18                              ## Abbrev [18] 0x861:0x4f DW_TAG_subprogram
	.quad	Lfunc_begin8                    ## DW_AT_low_pc
.set Lset29, Lfunc_end8-Lfunc_begin8    ## DW_AT_high_pc
	.long	Lset29
	.byte	1                               ## DW_AT_frame_base
	.byte	86
	.long	559                             ## DW_AT_name
	.byte	1                               ## DW_AT_decl_file
	.byte	67                              ## DW_AT_decl_line
                                        ## DW_AT_prototyped
	.byte	16                              ## Abbrev [16] 0x876:0xe DW_TAG_formal_parameter
	.byte	2                               ## DW_AT_location
	.byte	145
	.byte	64
	.long	224                             ## DW_AT_name
	.byte	1                               ## DW_AT_decl_file
	.byte	67                              ## DW_AT_decl_line
	.long	2709                            ## DW_AT_type
	.byte	16                              ## Abbrev [16] 0x884:0xf DW_TAG_formal_parameter
	.byte	3                               ## DW_AT_location
	.byte	145
	.ascii	"\270\177"
	.long	1028                            ## DW_AT_name
	.byte	1                               ## DW_AT_decl_file
	.byte	67                              ## DW_AT_decl_line
	.long	2709                            ## DW_AT_type
	.byte	4                               ## Abbrev [4] 0x893:0xe DW_TAG_variable
	.byte	2                               ## DW_AT_location
	.byte	145
	.byte	80
	.long	1032                            ## DW_AT_name
	.byte	1                               ## DW_AT_decl_file
	.byte	69                              ## DW_AT_decl_line
	.long	2993                            ## DW_AT_type
	.byte	4                               ## Abbrev [4] 0x8a1:0xe DW_TAG_variable
	.byte	2                               ## DW_AT_location
	.byte	145
	.byte	72
	.long	1037                            ## DW_AT_name
	.byte	1                               ## DW_AT_decl_file
	.byte	69                              ## DW_AT_decl_line
	.long	3005                            ## DW_AT_type
	.byte	0                               ## End Of Children Mark
	.byte	15                              ## Abbrev [15] 0x8b0:0x56 DW_TAG_subprogram
	.quad	Lfunc_begin9                    ## DW_AT_low_pc
.set Lset30, Lfunc_end9-Lfunc_begin9    ## DW_AT_high_pc
	.long	Lset30
	.byte	1                               ## DW_AT_frame_base
	.byte	86
	.long	563                             ## DW_AT_name
	.byte	1                               ## DW_AT_decl_file
	.byte	162                             ## DW_AT_decl_line
                                        ## DW_AT_prototyped
	.long	2702                            ## DW_AT_type
	.byte	16                              ## Abbrev [16] 0x8c9:0xf DW_TAG_formal_parameter
	.byte	3                               ## DW_AT_location
	.byte	145
	.ascii	"\350~"
	.long	224                             ## DW_AT_name
	.byte	1                               ## DW_AT_decl_file
	.byte	162                             ## DW_AT_decl_line
	.long	2709                            ## DW_AT_type
	.byte	4                               ## Abbrev [4] 0x8d8:0xf DW_TAG_variable
	.byte	3                               ## DW_AT_location
	.byte	145
	.ascii	"\260\177"
	.long	1041                            ## DW_AT_name
	.byte	1                               ## DW_AT_decl_file
	.byte	164                             ## DW_AT_decl_line
	.long	3017                            ## DW_AT_type
	.byte	4                               ## Abbrev [4] 0x8e7:0xf DW_TAG_variable
	.byte	3                               ## DW_AT_location
	.byte	145
	.ascii	"\340~"
	.long	916                             ## DW_AT_name
	.byte	1                               ## DW_AT_decl_file
	.byte	165                             ## DW_AT_decl_line
	.long	1564                            ## DW_AT_type
	.byte	4                               ## Abbrev [4] 0x8f6:0xf DW_TAG_variable
	.byte	3                               ## DW_AT_location
	.byte	145
	.ascii	"\370~"
	.long	940                             ## DW_AT_name
	.byte	1                               ## DW_AT_decl_file
	.byte	168                             ## DW_AT_decl_line
	.long	3029                            ## DW_AT_type
	.byte	0                               ## End Of Children Mark
	.byte	18                              ## Abbrev [18] 0x906:0xa8 DW_TAG_subprogram
	.quad	Lfunc_begin11                   ## DW_AT_low_pc
.set Lset31, Lfunc_end11-Lfunc_begin11  ## DW_AT_high_pc
	.long	Lset31
	.byte	1                               ## DW_AT_frame_base
	.byte	86
	.long	574                             ## DW_AT_name
	.byte	1                               ## DW_AT_decl_file
	.byte	196                             ## DW_AT_decl_line
                                        ## DW_AT_prototyped
	.byte	16                              ## Abbrev [16] 0x91b:0xf DW_TAG_formal_parameter
	.byte	3                               ## DW_AT_location
	.byte	145
	.ascii	"\267\177"
	.long	1156                            ## DW_AT_name
	.byte	1                               ## DW_AT_decl_file
	.byte	196                             ## DW_AT_decl_line
	.long	2702                            ## DW_AT_type
	.byte	4                               ## Abbrev [4] 0x92a:0xf DW_TAG_variable
	.byte	3                               ## DW_AT_location
	.byte	145
	.ascii	"\270\177"
	.long	1164                            ## DW_AT_name
	.byte	1                               ## DW_AT_decl_file
	.byte	198                             ## DW_AT_decl_line
	.long	2724                            ## DW_AT_type
	.byte	4                               ## Abbrev [4] 0x939:0xe DW_TAG_variable
	.byte	2                               ## DW_AT_location
	.byte	145
	.byte	96
	.long	1168                            ## DW_AT_name
	.byte	1                               ## DW_AT_decl_file
	.byte	199                             ## DW_AT_decl_line
	.long	2893                            ## DW_AT_type
	.byte	4                               ## Abbrev [4] 0x947:0xe DW_TAG_variable
	.byte	2                               ## DW_AT_location
	.byte	145
	.byte	64
	.long	214                             ## DW_AT_name
	.byte	1                               ## DW_AT_decl_file
	.byte	200                             ## DW_AT_decl_line
	.long	493                             ## DW_AT_type
	.byte	4                               ## Abbrev [4] 0x955:0xf DW_TAG_variable
	.byte	3                               ## DW_AT_location
	.byte	145
	.ascii	"\260\177"
	.long	612                             ## DW_AT_name
	.byte	1                               ## DW_AT_decl_file
	.byte	201                             ## DW_AT_decl_line
	.long	440                             ## DW_AT_type
	.byte	5                               ## Abbrev [5] 0x964:0x1d DW_TAG_lexical_block
	.quad	Ltmp117                         ## DW_AT_low_pc
.set Lset32, Ltmp122-Ltmp117            ## DW_AT_high_pc
	.long	Lset32
	.byte	4                               ## Abbrev [4] 0x971:0xf DW_TAG_variable
	.byte	3                               ## DW_AT_location
	.byte	145
	.ascii	"\254\177"
	.long	653                             ## DW_AT_name
	.byte	1                               ## DW_AT_decl_file
	.byte	204                             ## DW_AT_decl_line
	.long	440                             ## DW_AT_type
	.byte	0                               ## End Of Children Mark
	.byte	5                               ## Abbrev [5] 0x981:0x2c DW_TAG_lexical_block
	.quad	Ltmp127                         ## DW_AT_low_pc
.set Lset33, Ltmp134-Ltmp127            ## DW_AT_high_pc
	.long	Lset33
	.byte	4                               ## Abbrev [4] 0x98e:0xf DW_TAG_variable
	.byte	3                               ## DW_AT_location
	.byte	145
	.ascii	"\240\177"
	.long	653                             ## DW_AT_name
	.byte	1                               ## DW_AT_decl_file
	.byte	211                             ## DW_AT_decl_line
	.long	1564                            ## DW_AT_type
	.byte	4                               ## Abbrev [4] 0x99d:0xf DW_TAG_variable
	.byte	3                               ## DW_AT_location
	.byte	145
	.ascii	"\230\177"
	.long	916                             ## DW_AT_name
	.byte	1                               ## DW_AT_decl_file
	.byte	211                             ## DW_AT_decl_line
	.long	1564                            ## DW_AT_type
	.byte	0                               ## End Of Children Mark
	.byte	0                               ## End Of Children Mark
	.byte	18                              ## Abbrev [18] 0x9ae:0x32 DW_TAG_subprogram
	.quad	Lfunc_begin12                   ## DW_AT_low_pc
.set Lset34, Lfunc_end12-Lfunc_begin12  ## DW_AT_high_pc
	.long	Lset34
	.byte	1                               ## DW_AT_frame_base
	.byte	86
	.long	583                             ## DW_AT_name
	.byte	1                               ## DW_AT_decl_file
	.byte	61                              ## DW_AT_decl_line
                                        ## DW_AT_prototyped
	.byte	16                              ## Abbrev [16] 0x9c3:0xe DW_TAG_formal_parameter
	.byte	2                               ## DW_AT_location
	.byte	145
	.byte	88
	.long	1172                            ## DW_AT_name
	.byte	1                               ## DW_AT_decl_file
	.byte	61                              ## DW_AT_decl_line
	.long	1564                            ## DW_AT_type
	.byte	4                               ## Abbrev [4] 0x9d1:0xe DW_TAG_variable
	.byte	2                               ## DW_AT_location
	.byte	145
	.byte	96
	.long	1175                            ## DW_AT_name
	.byte	1                               ## DW_AT_decl_file
	.byte	63                              ## DW_AT_decl_line
	.long	2893                            ## DW_AT_type
	.byte	0                               ## End Of Children Mark
	.byte	15                              ## Abbrev [15] 0x9e0:0xae DW_TAG_subprogram
	.quad	Lfunc_begin13                   ## DW_AT_low_pc
.set Lset35, Lfunc_end13-Lfunc_begin13  ## DW_AT_high_pc
	.long	Lset35
	.byte	1                               ## DW_AT_frame_base
	.byte	86
	.long	592                             ## DW_AT_name
	.byte	1                               ## DW_AT_decl_file
	.byte	176                             ## DW_AT_decl_line
                                        ## DW_AT_prototyped
	.long	2702                            ## DW_AT_type
	.byte	16                              ## Abbrev [16] 0x9f9:0xf DW_TAG_formal_parameter
	.byte	3                               ## DW_AT_location
	.byte	145
	.ascii	"\330~"
	.long	224                             ## DW_AT_name
	.byte	1                               ## DW_AT_decl_file
	.byte	176                             ## DW_AT_decl_line
	.long	2709                            ## DW_AT_type
	.byte	16                              ## Abbrev [16] 0xa08:0xf DW_TAG_formal_parameter
	.byte	3                               ## DW_AT_location
	.byte	145
	.ascii	"\327~"
	.long	1156                            ## DW_AT_name
	.byte	1                               ## DW_AT_decl_file
	.byte	176                             ## DW_AT_decl_line
	.long	2702                            ## DW_AT_type
	.byte	4                               ## Abbrev [4] 0xa17:0xf DW_TAG_variable
	.byte	3                               ## DW_AT_location
	.byte	145
	.ascii	"\326~"
	.long	1178                            ## DW_AT_name
	.byte	1                               ## DW_AT_decl_file
	.byte	178                             ## DW_AT_decl_line
	.long	2702                            ## DW_AT_type
	.byte	4                               ## Abbrev [4] 0xa26:0xf DW_TAG_variable
	.byte	3                               ## DW_AT_location
	.byte	145
	.ascii	"\260\177"
	.long	1041                            ## DW_AT_name
	.byte	1                               ## DW_AT_decl_file
	.byte	179                             ## DW_AT_decl_line
	.long	3017                            ## DW_AT_type
	.byte	4                               ## Abbrev [4] 0xa35:0xf DW_TAG_variable
	.byte	3                               ## DW_AT_location
	.byte	145
	.ascii	"\240\177"
	.long	1183                            ## DW_AT_name
	.byte	1                               ## DW_AT_decl_file
	.byte	180                             ## DW_AT_decl_line
	.long	3129                            ## DW_AT_type
	.byte	4                               ## Abbrev [4] 0xa44:0xf DW_TAG_variable
	.byte	3                               ## DW_AT_location
	.byte	145
	.ascii	"\310~"
	.long	916                             ## DW_AT_name
	.byte	1                               ## DW_AT_decl_file
	.byte	181                             ## DW_AT_decl_line
	.long	1564                            ## DW_AT_type
	.byte	5                               ## Abbrev [5] 0xa53:0x3a DW_TAG_lexical_block
	.quad	Ltmp141                         ## DW_AT_low_pc
.set Lset36, Ltmp146-Ltmp141            ## DW_AT_high_pc
	.long	Lset36
	.byte	4                               ## Abbrev [4] 0xa60:0xf DW_TAG_variable
	.byte	3                               ## DW_AT_location
	.byte	145
	.ascii	"\350~"
	.long	940                             ## DW_AT_name
	.byte	1                               ## DW_AT_decl_file
	.byte	188                             ## DW_AT_decl_line
	.long	3029                            ## DW_AT_type
	.byte	5                               ## Abbrev [5] 0xa6f:0x1d DW_TAG_lexical_block
	.quad	Ltmp141                         ## DW_AT_low_pc
.set Lset37, Ltmp145-Ltmp141            ## DW_AT_high_pc
	.long	Lset37
	.byte	4                               ## Abbrev [4] 0xa7c:0xf DW_TAG_variable
	.byte	3                               ## DW_AT_location
	.byte	145
	.ascii	"\304~"
	.long	653                             ## DW_AT_name
	.byte	1                               ## DW_AT_decl_file
	.byte	186                             ## DW_AT_decl_line
	.long	440                             ## DW_AT_type
	.byte	0                               ## End Of Children Mark
	.byte	0                               ## End Of Children Mark
	.byte	0                               ## End Of Children Mark
	.byte	11                              ## Abbrev [11] 0xa8e:0x7 DW_TAG_base_type
	.long	602                             ## DW_AT_name
	.byte	2                               ## DW_AT_encoding
	.byte	1                               ## DW_AT_byte_size
	.byte	24                              ## Abbrev [24] 0xa95:0x5 DW_TAG_pointer_type
	.long	404                             ## DW_AT_type
	.byte	24                              ## Abbrev [24] 0xa9a:0x5 DW_TAG_pointer_type
	.long	2719                            ## DW_AT_type
	.byte	31                              ## Abbrev [31] 0xa9f:0x5 DW_TAG_volatile_type
	.long	409                             ## DW_AT_type
	.byte	27                              ## Abbrev [27] 0xaa4:0xb DW_TAG_typedef
	.long	2735                            ## DW_AT_type
	.long	622                             ## DW_AT_name
	.byte	4                               ## DW_AT_decl_file
	.byte	31                              ## DW_AT_decl_line
	.byte	11                              ## Abbrev [11] 0xaaf:0x7 DW_TAG_base_type
	.long	631                             ## DW_AT_name
	.byte	7                               ## DW_AT_encoding
	.byte	8                               ## DW_AT_byte_size
	.byte	32                              ## Abbrev [32] 0xab6:0x52 DW_TAG_structure_type
	.long	657                             ## DW_AT_name
	.byte	32                              ## DW_AT_byte_size
	.byte	5                               ## DW_AT_decl_file
	.byte	86                              ## DW_AT_decl_line
	.byte	4                               ## DW_AT_alignment
	.byte	30                              ## Abbrev [30] 0xabf:0xc DW_TAG_member
	.long	664                             ## DW_AT_name
	.long	1584                            ## DW_AT_type
	.byte	5                               ## DW_AT_decl_file
	.byte	87                              ## DW_AT_decl_line
	.byte	0                               ## DW_AT_data_member_location
	.byte	30                              ## Abbrev [30] 0xacb:0xc DW_TAG_member
	.long	670                             ## DW_AT_name
	.long	2824                            ## DW_AT_type
	.byte	5                               ## DW_AT_decl_file
	.byte	88                              ## DW_AT_decl_line
	.byte	8                               ## DW_AT_data_member_location
	.byte	30                              ## Abbrev [30] 0xad7:0xc DW_TAG_member
	.long	616                             ## DW_AT_name
	.long	2842                            ## DW_AT_type
	.byte	5                               ## DW_AT_decl_file
	.byte	89                              ## DW_AT_decl_line
	.byte	10                              ## DW_AT_data_member_location
	.byte	30                              ## Abbrev [30] 0xae3:0xc DW_TAG_member
	.long	715                             ## DW_AT_name
	.long	2860                            ## DW_AT_type
	.byte	5                               ## DW_AT_decl_file
	.byte	90                              ## DW_AT_decl_line
	.byte	12                              ## DW_AT_data_member_location
	.byte	30                              ## Abbrev [30] 0xaef:0xc DW_TAG_member
	.long	219                             ## DW_AT_name
	.long	2871                            ## DW_AT_type
	.byte	5                               ## DW_AT_decl_file
	.byte	91                              ## DW_AT_decl_line
	.byte	16                              ## DW_AT_data_member_location
	.byte	30                              ## Abbrev [30] 0xafb:0xc DW_TAG_member
	.long	758                             ## DW_AT_name
	.long	1571                            ## DW_AT_type
	.byte	5                               ## DW_AT_decl_file
	.byte	92                              ## DW_AT_decl_line
	.byte	24                              ## DW_AT_data_member_location
	.byte	0                               ## End Of Children Mark
	.byte	27                              ## Abbrev [27] 0xb08:0xb DW_TAG_typedef
	.long	2835                            ## DW_AT_type
	.long	677                             ## DW_AT_name
	.byte	6                               ## DW_AT_decl_file
	.byte	30                              ## DW_AT_decl_line
	.byte	11                              ## Abbrev [11] 0xb13:0x7 DW_TAG_base_type
	.long	685                             ## DW_AT_name
	.byte	5                               ## DW_AT_encoding
	.byte	2                               ## DW_AT_byte_size
	.byte	27                              ## Abbrev [27] 0xb1a:0xb DW_TAG_typedef
	.long	2853                            ## DW_AT_type
	.long	691                             ## DW_AT_name
	.byte	7                               ## DW_AT_decl_file
	.byte	31                              ## DW_AT_decl_line
	.byte	11                              ## Abbrev [11] 0xb25:0x7 DW_TAG_base_type
	.long	700                             ## DW_AT_name
	.byte	7                               ## DW_AT_encoding
	.byte	2                               ## DW_AT_byte_size
	.byte	27                              ## Abbrev [27] 0xb2c:0xb DW_TAG_typedef
	.long	1536                            ## DW_AT_type
	.long	722                             ## DW_AT_name
	.byte	8                               ## DW_AT_decl_file
	.byte	31                              ## DW_AT_decl_line
	.byte	27                              ## Abbrev [27] 0xb37:0xb DW_TAG_typedef
	.long	2882                            ## DW_AT_type
	.long	731                             ## DW_AT_name
	.byte	10                              ## DW_AT_decl_file
	.byte	32                              ## DW_AT_decl_line
	.byte	27                              ## Abbrev [27] 0xb42:0xb DW_TAG_typedef
	.long	1564                            ## DW_AT_type
	.long	740                             ## DW_AT_name
	.byte	9                               ## DW_AT_decl_file
	.byte	64                              ## DW_AT_decl_line
	.byte	8                               ## Abbrev [8] 0xb4d:0xc DW_TAG_array_type
	.long	1564                            ## DW_AT_type
	.byte	9                               ## Abbrev [9] 0xb52:0x6 DW_TAG_subrange_type
	.long	416                             ## DW_AT_type
	.byte	2                               ## DW_AT_count
	.byte	0                               ## End Of Children Mark
	.byte	11                              ## Abbrev [11] 0xb59:0x7 DW_TAG_base_type
	.long	830                             ## DW_AT_name
	.byte	8                               ## DW_AT_encoding
	.byte	1                               ## DW_AT_byte_size
	.byte	24                              ## Abbrev [24] 0xb60:0x5 DW_TAG_pointer_type
	.long	409                             ## DW_AT_type
	.byte	33                              ## Abbrev [33] 0xb65:0x24 DW_TAG_structure_type
	.long	944                             ## DW_AT_name
	.byte	16                              ## DW_AT_byte_size
	.byte	13                              ## DW_AT_decl_file
	.short	421                             ## DW_AT_decl_line
	.byte	34                              ## Abbrev [34] 0xb6e:0xd DW_TAG_member
	.long	954                             ## DW_AT_name
	.long	2953                            ## DW_AT_type
	.byte	13                              ## DW_AT_decl_file
	.short	422                             ## DW_AT_decl_line
	.byte	0                               ## DW_AT_data_member_location
	.byte	34                              ## Abbrev [34] 0xb7b:0xd DW_TAG_member
	.long	1005                            ## DW_AT_name
	.long	440                             ## DW_AT_type
	.byte	13                              ## DW_AT_decl_file
	.short	423                             ## DW_AT_decl_line
	.byte	8                               ## DW_AT_data_member_location
	.byte	0                               ## End Of Children Mark
	.byte	27                              ## Abbrev [27] 0xb89:0xb DW_TAG_typedef
	.long	2964                            ## DW_AT_type
	.long	964                             ## DW_AT_name
	.byte	12                              ## DW_AT_decl_file
	.byte	31                              ## DW_AT_decl_line
	.byte	27                              ## Abbrev [27] 0xb94:0xb DW_TAG_typedef
	.long	2975                            ## DW_AT_type
	.long	970                             ## DW_AT_name
	.byte	11                              ## DW_AT_decl_file
	.byte	83                              ## DW_AT_decl_line
	.byte	27                              ## Abbrev [27] 0xb9f:0xb DW_TAG_typedef
	.long	2986                            ## DW_AT_type
	.long	985                             ## DW_AT_name
	.byte	9                               ## DW_AT_decl_file
	.byte	61                              ## DW_AT_decl_line
	.byte	11                              ## Abbrev [11] 0xbaa:0x7 DW_TAG_base_type
	.long	995                             ## DW_AT_name
	.byte	5                               ## DW_AT_encoding
	.byte	8                               ## DW_AT_byte_size
	.byte	8                               ## Abbrev [8] 0xbb1:0xc DW_TAG_array_type
	.long	2709                            ## DW_AT_type
	.byte	9                               ## Abbrev [9] 0xbb6:0x6 DW_TAG_subrange_type
	.long	416                             ## DW_AT_type
	.byte	4                               ## DW_AT_count
	.byte	0                               ## End Of Children Mark
	.byte	8                               ## Abbrev [8] 0xbbd:0xc DW_TAG_array_type
	.long	2709                            ## DW_AT_type
	.byte	9                               ## Abbrev [9] 0xbc2:0x6 DW_TAG_subrange_type
	.long	416                             ## DW_AT_type
	.byte	1                               ## DW_AT_count
	.byte	0                               ## End Of Children Mark
	.byte	8                               ## Abbrev [8] 0xbc9:0xc DW_TAG_array_type
	.long	2724                            ## DW_AT_type
	.byte	9                               ## Abbrev [9] 0xbce:0x6 DW_TAG_subrange_type
	.long	416                             ## DW_AT_type
	.byte	8                               ## DW_AT_count
	.byte	0                               ## End Of Children Mark
	.byte	35                              ## Abbrev [35] 0xbd5:0xc DW_TAG_typedef
	.long	3041                            ## DW_AT_type
	.long	1046                            ## DW_AT_name
	.byte	13                              ## DW_AT_decl_file
	.short	444                             ## DW_AT_decl_line
	.byte	33                              ## Abbrev [33] 0xbe1:0x58 DW_TAG_structure_type
	.long	1060                            ## DW_AT_name
	.byte	56                              ## DW_AT_byte_size
	.byte	13                              ## DW_AT_decl_file
	.short	434                             ## DW_AT_decl_line
	.byte	34                              ## Abbrev [34] 0xbea:0xd DW_TAG_member
	.long	1072                            ## DW_AT_name
	.long	2953                            ## DW_AT_type
	.byte	13                              ## DW_AT_decl_file
	.short	435                             ## DW_AT_decl_line
	.byte	0                               ## DW_AT_data_member_location
	.byte	34                              ## Abbrev [34] 0xbf7:0xd DW_TAG_member
	.long	1086                            ## DW_AT_name
	.long	1571                            ## DW_AT_type
	.byte	13                              ## DW_AT_decl_file
	.short	436                             ## DW_AT_decl_line
	.byte	8                               ## DW_AT_data_member_location
	.byte	34                              ## Abbrev [34] 0xc04:0xd DW_TAG_member
	.long	1100                            ## DW_AT_name
	.long	1607                            ## DW_AT_type
	.byte	13                              ## DW_AT_decl_file
	.short	437                             ## DW_AT_decl_line
	.byte	16                              ## DW_AT_data_member_location
	.byte	34                              ## Abbrev [34] 0xc11:0xd DW_TAG_member
	.long	1113                            ## DW_AT_name
	.long	1607                            ## DW_AT_type
	.byte	13                              ## DW_AT_decl_file
	.short	441                             ## DW_AT_decl_line
	.byte	24                              ## DW_AT_data_member_location
	.byte	34                              ## Abbrev [34] 0xc1e:0xd DW_TAG_member
	.long	1133                            ## DW_AT_name
	.long	552                             ## DW_AT_type
	.byte	13                              ## DW_AT_decl_file
	.short	442                             ## DW_AT_decl_line
	.byte	32                              ## DW_AT_data_member_location
	.byte	34                              ## Abbrev [34] 0xc2b:0xd DW_TAG_member
	.long	1143                            ## DW_AT_name
	.long	440                             ## DW_AT_type
	.byte	13                              ## DW_AT_decl_file
	.short	443                             ## DW_AT_decl_line
	.byte	52                              ## DW_AT_data_member_location
	.byte	0                               ## End Of Children Mark
	.byte	8                               ## Abbrev [8] 0xc39:0xc DW_TAG_array_type
	.long	2724                            ## DW_AT_type
	.byte	9                               ## Abbrev [9] 0xc3e:0x6 DW_TAG_subrange_type
	.long	416                             ## DW_AT_type
	.byte	2                               ## DW_AT_count
	.byte	0                               ## End Of Children Mark
	.byte	0                               ## End Of Children Mark
Ldebug_info_end0:
	.section	__DWARF,__debug_ranges,regular,debug
Ldebug_range:
Ldebug_ranges0:
.set Lset38, Ltmp32-Lfunc_begin0
	.quad	Lset38
.set Lset39, Ltmp35-Lfunc_begin0
	.quad	Lset39
.set Lset40, Ltmp36-Lfunc_begin0
	.quad	Lset40
.set Lset41, Ltmp37-Lfunc_begin0
	.quad	Lset41
	.quad	0
	.quad	0
	.section	__DWARF,__debug_str,regular,debug
Linfo_string:
	.asciz	"clang version 20.1.2 (https://github.com/ziglang/zig-bootstrap 7ef74e656cf8ddbd6bf891a8475892aa1afa6891)" ## string offset=0
	.asciz	"vmm/guest/pid1.c"              ## string offset=105
	.asciz	"/"                             ## string offset=122
	.asciz	"/home/user/macos-uvm"          ## string offset=124
	.asciz	"flags_name"                    ## string offset=145
	.asciz	"char"                          ## string offset=156
	.asciz	"__ARRAY_SIZE_TYPE__"           ## string offset=161
	.asciz	"wanted"                        ## string offset=181
	.asciz	"int"                           ## string offset=188
	.asciz	"args"                          ## string offset=192
	.asciz	"bootargs"                      ## string offset=197
	.asciz	"helpers"                       ## string offset=206
	.asciz	"text"                          ## string offset=214
	.asciz	"data"                          ## string offset=219
	.asciz	"path"                          ## string offset=224
	.asciz	"unsigned int"                  ## string offset=229
	.asciz	"SYS_exit"                      ## string offset=242
	.asciz	"SYS_fork"                      ## string offset=251
	.asciz	"SYS_read"                      ## string offset=260
	.asciz	"SYS_write"                     ## string offset=269
	.asciz	"SYS_open"                      ## string offset=279
	.asciz	"SYS_close"                     ## string offset=288
	.asciz	"SYS_wait4"                     ## string offset=298
	.asciz	"SYS_access"                    ## string offset=308
	.asciz	"SYS_kill"                      ## string offset=319
	.asciz	"SYS_setpriority"               ## string offset=328
	.asciz	"SYS_sigaction"                 ## string offset=344
	.asciz	"SYS_pread"                     ## string offset=358
	.asciz	"SYS_execve"                    ## string offset=368
	.asciz	"SYS_fcntl"                     ## string offset=379
	.asciz	"SYS_gettimeofday"              ## string offset=389
	.asciz	"SYS_select"                    ## string offset=406
	.asciz	"SYS_sysctlbyname"              ## string offset=417
	.asciz	"SYS_kqueue"                    ## string offset=434
	.asciz	"SYS_kevent"                    ## string offset=445
	.asciz	"ADVISE"                        ## string offset=456
	.asciz	"LATER"                         ## string offset=463
	.asciz	"long"                          ## string offset=469
	.asciz	"uintptr_t"                     ## string offset=474
	.asciz	"unsigned long"                 ## string offset=484
	.asciz	"size_t"                        ## string offset=498
	.asciz	"memset"                        ## string offset=505
	.asciz	"start"                         ## string offset=512
	.asciz	"call"                          ## string offset=518
	.asciz	"handle_all"                    ## string offset=523
	.asciz	"handle"                        ## string offset=534
	.asciz	"choice"                        ## string offset=541
	.asciz	"warm"                          ## string offset=548
	.asciz	"fork_"                         ## string offset=553
	.asciz	"run"                           ## string offset=559
	.asciz	"sign"                          ## string offset=563
	.asciz	"cache"                         ## string offset=568
	.asciz	"sign_all"                      ## string offset=574
	.asciz	"sleep_us"                      ## string offset=583
	.asciz	"sign_rest"                     ## string offset=592
	.asciz	"_Bool"                         ## string offset=602
	.asciz	"p"                             ## string offset=608
	.asciz	"c"                             ## string offset=610
	.asciz	"n"                             ## string offset=612
	.asciz	"q"                             ## string offset=614
	.asciz	"flags"                         ## string offset=616
	.asciz	"uint64_t"                      ## string offset=622
	.asciz	"unsigned long long"            ## string offset=631
	.asciz	"kq"                            ## string offset=650
	.asciz	"i"                             ## string offset=653
	.asciz	"e"                             ## string offset=655
	.asciz	"kevent"                        ## string offset=657
	.asciz	"ident"                         ## string offset=664
	.asciz	"filter"                        ## string offset=670
	.asciz	"int16_t"                       ## string offset=677
	.asciz	"short"                         ## string offset=685
	.asciz	"uint16_t"                      ## string offset=691
	.asciz	"unsigned short"                ## string offset=700
	.asciz	"fflags"                        ## string offset=715
	.asciz	"uint32_t"                      ## string offset=722
	.asciz	"intptr_t"                      ## string offset=731
	.asciz	"__darwin_intptr_t"             ## string offset=740
	.asciz	"udata"                         ## string offset=758
	.asciz	"ahead"                         ## string offset=764
	.asciz	"first"                         ## string offset=770
	.asciz	"status"                        ## string offset=776
	.asciz	"pid"                           ## string offset=783
	.asciz	"ended"                         ## string offset=787
	.asciz	"wait"                          ## string offset=793
	.asciz	"number"                        ## string offset=798
	.asciz	"a"                             ## string offset=805
	.asciz	"b"                             ## string offset=807
	.asciz	"d"                             ## string offset=809
	.asciz	"f"                             ## string offset=811
	.asciz	"r10"                           ## string offset=813
	.asciz	"r8"                            ## string offset=817
	.asciz	"r9"                            ## string offset=820
	.asciz	"failed"                        ## string offset=823
	.asciz	"unsigned char"                 ## string offset=830
	.asciz	"how"                           ## string offset=844
	.asciz	"sig"                           ## string offset=848
	.asciz	"sa"                            ## string offset=852
	.asciz	"handler"                       ## string offset=855
	.asciz	"trampoline"                    ## string offset=863
	.asciz	"mask"                          ## string offset=874
	.asciz	"name"                          ## string offset=879
	.asciz	"otherwise"                     ## string offset=884
	.asciz	"size"                          ## string offset=894
	.asciz	"which"                         ## string offset=899
	.asciz	"names"                         ## string offset=905
	.asciz	"more"                          ## string offset=911
	.asciz	"fd"                            ## string offset=916
	.asciz	"file"                          ## string offset=919
	.asciz	"part"                          ## string offset=924
	.asciz	"end"                           ## string offset=929
	.asciz	"line"                          ## string offset=933
	.asciz	"v"                             ## string offset=938
	.asciz	"all"                           ## string offset=940
	.asciz	"radvisory"                     ## string offset=944
	.asciz	"ra_offset"                     ## string offset=954
	.asciz	"off_t"                         ## string offset=964
	.asciz	"__darwin_off_t"                ## string offset=970
	.asciz	"__int64_t"                     ## string offset=985
	.asciz	"long long"                     ## string offset=995
	.asciz	"ra_count"                      ## string offset=1005
	.asciz	"at"                            ## string offset=1014
	.asciz	"stop"                          ## string offset=1017
	.asciz	"child"                         ## string offset=1022
	.asciz	"arg"                           ## string offset=1028
	.asciz	"argv"                          ## string offset=1032
	.asciz	"env"                           ## string offset=1037
	.asciz	"head"                          ## string offset=1041
	.asciz	"fsignatures_t"                 ## string offset=1046
	.asciz	"fsignatures"                   ## string offset=1060
	.asciz	"fs_file_start"                 ## string offset=1072
	.asciz	"fs_blob_start"                 ## string offset=1086
	.asciz	"fs_blob_size"                  ## string offset=1100
	.asciz	"fs_fsignatures_size"           ## string offset=1113
	.asciz	"fs_cdhash"                     ## string offset=1133
	.asciz	"fs_hash_type"                  ## string offset=1143
	.asciz	"at_once"                       ## string offset=1156
	.asciz	"now"                           ## string offset=1164
	.asciz	"day"                           ## string offset=1168
	.asciz	"us"                            ## string offset=1172
	.asciz	"tv"                            ## string offset=1175
	.asciz	"done"                          ## string offset=1178
	.asciz	"rest"                          ## string offset=1183
	.section	__DWARF,__apple_names,regular,debug
Lnames_begin:
	.long	1212240712                      ## Header Magic
	.short	1                               ## Header Version
	.short	0                               ## Header Hash Function
	.long	11                              ## Header Bucket Count
	.long	22                              ## Header Hash Count
	.long	12                              ## Header Data Length
	.long	0                               ## HeaderData Die Offset Base
	.long	1                               ## HeaderData Atom Count
	.short	1                               ## DW_ATOM_die_offset
	.short	6                               ## DW_FORM_data4
	.long	0                               ## Bucket 0
	.long	1                               ## Bucket 1
	.long	3                               ## Bucket 2
	.long	5                               ## Bucket 3
	.long	6                               ## Bucket 4
	.long	10                              ## Bucket 5
	.long	14                              ## Bucket 6
	.long	15                              ## Bucket 7
	.long	16                              ## Bucket 8
	.long	18                              ## Bucket 9
	.long	21                              ## Bucket 10
	.long	193505114                       ## Hash in Bucket 0
	.long	2090087154                      ## Hash in Bucket 1
	.long	2090608114                      ## Hash in Bucket 1
	.long	164842757                       ## Hash in Bucket 2
	.long	2090756362                      ## Hash in Bucket 2
	.long	1488845702                      ## Hash in Bucket 3
	.long	255155641                       ## Hash in Bucket 4
	.long	613317896                       ## Hash in Bucket 4
	.long	-2026254670                     ## Hash in Bucket 4
	.long	-1771082775                     ## Hash in Bucket 4
	.long	26269809                        ## Hash in Bucket 5
	.long	1021497592                      ## Hash in Bucket 5
	.long	2090140673                      ## Hash in Bucket 5
	.long	2090176863                      ## Hash in Bucket 5
	.long	2090859612                      ## Hash in Bucket 6
	.long	2090724214                      ## Hash in Bucket 7
	.long	274811347                       ## Hash in Bucket 8
	.long	759225651                       ## Hash in Bucket 8
	.long	226670640                       ## Hash in Bucket 9
	.long	259232950                       ## Hash in Bucket 9
	.long	-161064624                      ## Hash in Bucket 9
	.long	673741166                       ## Hash in Bucket 10
.set Lset42, LNames16-Lnames_begin      ## Offset in Bucket 0
	.long	Lset42
.set Lset43, LNames2-Lnames_begin       ## Offset in Bucket 1
	.long	Lset43
.set Lset44, LNames7-Lnames_begin       ## Offset in Bucket 1
	.long	Lset44
.set Lset45, LNames20-Lnames_begin      ## Offset in Bucket 2
	.long	Lset45
.set Lset46, LNames5-Lnames_begin       ## Offset in Bucket 2
	.long	Lset46
.set Lset47, LNames3-Lnames_begin       ## Offset in Bucket 3
	.long	Lset47
.set Lset48, LNames18-Lnames_begin      ## Offset in Bucket 4
	.long	Lset48
.set Lset49, LNames1-Lnames_begin       ## Offset in Bucket 4
	.long	Lset49
.set Lset50, LNames0-Lnames_begin       ## Offset in Bucket 4
	.long	Lset50
.set Lset51, LNames11-Lnames_begin      ## Offset in Bucket 4
	.long	Lset51
.set Lset52, LNames12-Lnames_begin      ## Offset in Bucket 5
	.long	Lset52
.set Lset53, LNames4-Lnames_begin       ## Offset in Bucket 5
	.long	Lset53
.set Lset54, LNames10-Lnames_begin      ## Offset in Bucket 5
	.long	Lset54
.set Lset55, LNames6-Lnames_begin       ## Offset in Bucket 5
	.long	Lset55
.set Lset56, LNames14-Lnames_begin      ## Offset in Bucket 6
	.long	Lset56
.set Lset57, LNames17-Lnames_begin      ## Offset in Bucket 7
	.long	Lset57
.set Lset58, LNames9-Lnames_begin       ## Offset in Bucket 8
	.long	Lset58
.set Lset59, LNames21-Lnames_begin      ## Offset in Bucket 8
	.long	Lset59
.set Lset60, LNames8-Lnames_begin       ## Offset in Bucket 9
	.long	Lset60
.set Lset61, LNames15-Lnames_begin      ## Offset in Bucket 9
	.long	Lset61
.set Lset62, LNames13-Lnames_begin      ## Offset in Bucket 9
	.long	Lset62
.set Lset63, LNames19-Lnames_begin      ## Offset in Bucket 10
	.long	Lset63
LNames16:
	.long	559                             ## run
	.long	1                               ## Num DIEs
	.long	2145
	.long	0
LNames2:
	.long	192                             ## args
	.long	1                               ## Num DIEs
	.long	589
	.long	0
LNames7:
	.long	224                             ## path
	.long	1                               ## Num DIEs
	.long	1318
	.long	0
LNames20:
	.long	583                             ## sleep_us
	.long	1                               ## Num DIEs
	.long	2478
	.long	0
LNames5:
	.long	214                             ## text
	.long	1                               ## Num DIEs
	.long	826
	.long	0
LNames3:
	.long	197                             ## bootargs
	.long	1                               ## Num DIEs
	.long	610
	.long	0
LNames18:
	.long	568                             ## cache
	.long	1                               ## Num DIEs
	.long	1293
	.long	0
LNames1:
	.long	181                             ## wanted
	.long	1                               ## Num DIEs
	.long	88
	.long	0
LNames0:
	.long	145                             ## flags_name
	.long	1                               ## Num DIEs
	.long	67
	.long	0
LNames11:
	.long	523                             ## handle_all
	.long	1                               ## Num DIEs
	.long	1896
	.long	0
LNames12:
	.long	534                             ## handle
	.long	1                               ## Num DIEs
	.long	1960
	.long	0
LNames4:
	.long	206                             ## helpers
	.long	1                               ## Num DIEs
	.long	784
	.long	0
LNames10:
	.long	518                             ## call
	.long	1                               ## Num DIEs
	.long	1714
	.long	0
LNames6:
	.long	219                             ## data
	.long	1                               ## Num DIEs
	.long	847
	.long	0
LNames14:
	.long	548                             ## warm
	.long	1                               ## Num DIEs
	.long	805
	.long	0
LNames17:
	.long	563                             ## sign
	.long	1                               ## Num DIEs
	.long	2224
	.long	0
LNames9:
	.long	512                             ## start
	.long	1                               ## Num DIEs
	.long	46
	.long	0
LNames21:
	.long	592                             ## sign_rest
	.long	1                               ## Num DIEs
	.long	2528
	.long	0
LNames8:
	.long	505                             ## memset
	.long	1                               ## Num DIEs
	.long	1618
	.long	0
LNames15:
	.long	553                             ## fork_
	.long	1                               ## Num DIEs
	.long	2077
	.long	0
LNames13:
	.long	541                             ## choice
	.long	1                               ## Num DIEs
	.long	564
	.long	0
LNames19:
	.long	574                             ## sign_all
	.long	1                               ## Num DIEs
	.long	2310
	.long	0
	.section	__DWARF,__apple_objc,regular,debug
Lobjc_begin:
	.long	1212240712                      ## Header Magic
	.short	1                               ## Header Version
	.short	0                               ## Header Hash Function
	.long	1                               ## Header Bucket Count
	.long	0                               ## Header Hash Count
	.long	12                              ## Header Data Length
	.long	0                               ## HeaderData Die Offset Base
	.long	1                               ## HeaderData Atom Count
	.short	1                               ## DW_ATOM_die_offset
	.short	6                               ## DW_FORM_data4
	.long	-1                              ## Bucket 0
	.section	__DWARF,__apple_namespac,regular,debug
Lnamespac_begin:
	.long	1212240712                      ## Header Magic
	.short	1                               ## Header Version
	.short	0                               ## Header Hash Function
	.long	1                               ## Header Bucket Count
	.long	0                               ## Header Hash Count
	.long	12                              ## Header Data Length
	.long	0                               ## HeaderData Die Offset Base
	.long	1                               ## HeaderData Atom Count
	.short	1                               ## DW_ATOM_die_offset
	.short	6                               ## DW_FORM_data4
	.long	-1                              ## Bucket 0
	.section	__DWARF,__apple_types,regular,debug
Ltypes_begin:
	.long	1212240712                      ## Header Magic
	.short	1                               ## Header Version
	.short	0                               ## Header Hash Function
	.long	13                              ## Header Bucket Count
	.long	27                              ## Header Hash Count
	.long	20                              ## Header Data Length
	.long	0                               ## HeaderData Die Offset Base
	.long	3                               ## HeaderData Atom Count
	.short	1                               ## DW_ATOM_die_offset
	.short	6                               ## DW_FORM_data4
	.short	3                               ## DW_ATOM_die_tag
	.short	5                               ## DW_FORM_data2
	.short	4                               ## DW_ATOM_type_flags
	.short	11                              ## DW_FORM_data1
	.long	-1                              ## Bucket 0
	.long	0                               ## Bucket 1
	.long	3                               ## Bucket 2
	.long	4                               ## Bucket 3
	.long	-1                              ## Bucket 4
	.long	6                               ## Bucket 5
	.long	7                               ## Bucket 6
	.long	10                              ## Bucket 7
	.long	-1                              ## Bucket 8
	.long	15                              ## Bucket 9
	.long	-1                              ## Bucket 10
	.long	18                              ## Bucket 11
	.long	21                              ## Bucket 12
	.long	878862258                       ## Hash in Bucket 1
	.long	1078282830                      ## Hash in Bucket 1
	.long	-1304652851                     ## Hash in Bucket 1
	.long	-361472157                      ## Hash in Bucket 2
	.long	290711645                       ## Hash in Bucket 3
	.long	1950644907                      ## Hash in Bucket 3
	.long	-1622611670                     ## Hash in Bucket 5
	.long	-1921963995                     ## Hash in Bucket 6
	.long	-1920572709                     ## Hash in Bucket 6
	.long	-143589579                      ## Hash in Bucket 6
	.long	193495088                       ## Hash in Bucket 7
	.long	274395349                       ## Hash in Bucket 7
	.long	290644127                       ## Hash in Bucket 7
	.long	-2094661688                     ## Hash in Bucket 7
	.long	-1929616327                     ## Hash in Bucket 7
	.long	857652610                       ## Hash in Bucket 9
	.long	2090147939                      ## Hash in Bucket 9
	.long	2090479413                      ## Hash in Bucket 9
	.long	249311216                       ## Hash in Bucket 11
	.long	269569363                       ## Hash in Bucket 11
	.long	-594775205                      ## Hash in Bucket 11
	.long	148708338                       ## Hash in Bucket 12
	.long	290821634                       ## Hash in Bucket 12
	.long	466678419                       ## Hash in Bucket 12
	.long	-1293949264                     ## Hash in Bucket 12
	.long	-104093792                      ## Hash in Bucket 12
	.long	-103762318                      ## Hash in Bucket 12
.set Lset64, Ltypes15-Ltypes_begin      ## Offset in Bucket 1
	.long	Lset64
.set Lset65, Ltypes5-Ltypes_begin       ## Offset in Bucket 1
	.long	Lset65
.set Lset66, Ltypes3-Ltypes_begin       ## Offset in Bucket 1
	.long	Lset66
.set Lset67, Ltypes25-Ltypes_begin      ## Offset in Bucket 2
	.long	Lset67
.set Lset68, Ltypes16-Ltypes_begin      ## Offset in Bucket 3
	.long	Lset68
.set Lset69, Ltypes23-Ltypes_begin      ## Offset in Bucket 3
	.long	Lset69
.set Lset70, Ltypes12-Ltypes_begin      ## Offset in Bucket 5
	.long	Lset70
.set Lset71, Ltypes24-Ltypes_begin      ## Offset in Bucket 6
	.long	Lset71
.set Lset72, Ltypes18-Ltypes_begin      ## Offset in Bucket 6
	.long	Lset72
.set Lset73, Ltypes22-Ltypes_begin      ## Offset in Bucket 6
	.long	Lset73
.set Lset74, Ltypes2-Ltypes_begin       ## Offset in Bucket 7
	.long	Lset74
.set Lset75, Ltypes13-Ltypes_begin      ## Offset in Bucket 7
	.long	Lset75
.set Lset76, Ltypes14-Ltypes_begin      ## Offset in Bucket 7
	.long	Lset76
.set Lset77, Ltypes20-Ltypes_begin      ## Offset in Bucket 7
	.long	Lset77
.set Lset78, Ltypes17-Ltypes_begin      ## Offset in Bucket 7
	.long	Lset78
.set Lset79, Ltypes10-Ltypes_begin      ## Offset in Bucket 9
	.long	Lset79
.set Lset80, Ltypes0-Ltypes_begin       ## Offset in Bucket 9
	.long	Lset80
.set Lset81, Ltypes4-Ltypes_begin       ## Offset in Bucket 9
	.long	Lset81
.set Lset82, Ltypes8-Ltypes_begin       ## Offset in Bucket 11
	.long	Lset82
.set Lset83, Ltypes21-Ltypes_begin      ## Offset in Bucket 11
	.long	Lset83
.set Lset84, Ltypes1-Ltypes_begin       ## Offset in Bucket 11
	.long	Lset84
.set Lset85, Ltypes11-Ltypes_begin      ## Offset in Bucket 12
	.long	Lset85
.set Lset86, Ltypes9-Ltypes_begin       ## Offset in Bucket 12
	.long	Lset86
.set Lset87, Ltypes7-Ltypes_begin       ## Offset in Bucket 12
	.long	Lset87
.set Lset88, Ltypes26-Ltypes_begin      ## Offset in Bucket 12
	.long	Lset88
.set Lset89, Ltypes19-Ltypes_begin      ## Offset in Bucket 12
	.long	Lset89
.set Lset90, Ltypes6-Ltypes_begin       ## Offset in Bucket 12
	.long	Lset90
Ltypes15:
	.long	700                             ## unsigned short
	.long	1                               ## Num DIEs
	.long	2853
	.short	36
	.byte	0
	.long	0
Ltypes5:
	.long	474                             ## uintptr_t
	.long	1                               ## Num DIEs
	.long	1584
	.short	22
	.byte	0
	.long	0
Ltypes3:
	.long	229                             ## unsigned int
	.long	1                               ## Num DIEs
	.long	1536
	.short	36
	.byte	0
	.long	0
Ltypes25:
	.long	1046                            ## fsignatures_t
	.long	1                               ## Num DIEs
	.long	3029
	.short	22
	.byte	0
	.long	0
Ltypes16:
	.long	722                             ## uint32_t
	.long	1                               ## Num DIEs
	.long	2860
	.short	22
	.byte	0
	.long	0
Ltypes23:
	.long	985                             ## __int64_t
	.long	1                               ## Num DIEs
	.long	2975
	.short	22
	.byte	0
	.long	0
Ltypes12:
	.long	677                             ## int16_t
	.long	1                               ## Num DIEs
	.long	2824
	.short	22
	.byte	0
	.long	0
Ltypes24:
	.long	995                             ## long long
	.long	1                               ## Num DIEs
	.long	2986
	.short	36
	.byte	0
	.long	0
Ltypes18:
	.long	740                             ## __darwin_intptr_t
	.long	1                               ## Num DIEs
	.long	2882
	.short	22
	.byte	0
	.long	0
Ltypes22:
	.long	970                             ## __darwin_off_t
	.long	1                               ## Num DIEs
	.long	2964
	.short	22
	.byte	0
	.long	0
Ltypes2:
	.long	188                             ## int
	.long	1                               ## Num DIEs
	.long	440
	.short	36
	.byte	0
	.long	0
Ltypes13:
	.long	685                             ## short
	.long	1                               ## Num DIEs
	.long	2835
	.short	36
	.byte	0
	.long	0
Ltypes14:
	.long	691                             ## uint16_t
	.long	1                               ## Num DIEs
	.long	2842
	.short	22
	.byte	0
	.long	0
Ltypes20:
	.long	944                             ## radvisory
	.long	1                               ## Num DIEs
	.long	2917
	.short	19
	.byte	0
	.long	0
Ltypes17:
	.long	731                             ## intptr_t
	.long	1                               ## Num DIEs
	.long	2871
	.short	22
	.byte	0
	.long	0
Ltypes10:
	.long	631                             ## unsigned long long
	.long	1                               ## Num DIEs
	.long	2735
	.short	36
	.byte	0
	.long	0
Ltypes0:
	.long	156                             ## char
	.long	1                               ## Num DIEs
	.long	409
	.short	36
	.byte	0
	.long	0
Ltypes4:
	.long	469                             ## long
	.long	1                               ## Num DIEs
	.long	1564
	.short	36
	.byte	0
	.long	0
Ltypes8:
	.long	602                             ## _Bool
	.long	1                               ## Num DIEs
	.long	2702
	.short	36
	.byte	0
	.long	0
Ltypes21:
	.long	964                             ## off_t
	.long	1                               ## Num DIEs
	.long	2953
	.short	22
	.byte	0
	.long	0
Ltypes1:
	.long	161                             ## __ARRAY_SIZE_TYPE__
	.long	1                               ## Num DIEs
	.long	416
	.short	36
	.byte	0
	.long	0
Ltypes11:
	.long	657                             ## kevent
	.long	1                               ## Num DIEs
	.long	2742
	.short	19
	.byte	0
	.long	0
Ltypes9:
	.long	622                             ## uint64_t
	.long	1                               ## Num DIEs
	.long	2724
	.short	22
	.byte	0
	.long	0
Ltypes7:
	.long	498                             ## size_t
	.long	1                               ## Num DIEs
	.long	1607
	.short	22
	.byte	0
	.long	0
Ltypes26:
	.long	1060                            ## fsignatures
	.long	1                               ## Num DIEs
	.long	3041
	.short	19
	.byte	0
	.long	0
Ltypes19:
	.long	830                             ## unsigned char
	.long	1                               ## Num DIEs
	.long	2905
	.short	36
	.byte	0
	.long	0
Ltypes6:
	.long	484                             ## unsigned long
	.long	1                               ## Num DIEs
	.long	1595
	.short	36
	.byte	0
	.long	0
.subsections_via_symbols
	.section	__DWARF,__debug_line,regular,debug
Lsection_line:
Lline_table_start0:
