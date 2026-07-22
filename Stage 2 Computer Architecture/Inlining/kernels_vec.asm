===== sum_inl (-O2 -march=native -ftree-vectorize) =====
0000000000000000 <sum_inl>:
   0:	endbr64
   4:	test   %rsi,%rsi
   7:	je     f8 <sum_inl+0xf8>
   d:	lea    -0x1(%rsi),%rax
  11:	cmp    $0x6,%rax
  15:	jbe    104 <sum_inl+0x104>
  1b:	mov    %rsi,%rdx
  1e:	mov    %rdi,%rax
  21:	vpxor  %xmm1,%xmm1,%xmm1
  25:	shr    $0x3,%rdx
  29:	shl    $0x5,%rdx
  2d:	add    %rdi,%rdx
  30:	data16 cs nopw 0x0(%rax,%rax,1)
  3b:	nopl   0x0(%rax,%rax,1)
  40:	vmovdqu (%rax),%ymm3
  44:	add    $0x20,%rax
  48:	cmp    %rax,%rdx
  4b:	vpmulld %ymm3,%ymm3,%ymm0
  50:	vpaddd %ymm0,%ymm1,%ymm1
  54:	jne    40 <sum_inl+0x40>
  56:	vmovdqa %xmm1,%xmm0
  5a:	vextracti128 $0x1,%ymm1,%xmm1
  60:	mov    %rsi,%rdx
  63:	vpaddd %xmm1,%xmm0,%xmm1
  67:	and    $0xfffffffffffffff8,%rdx
  6b:	test   $0x7,%sil
  6f:	vpsrldq $0x8,%xmm1,%xmm0
  74:	vpaddd %xmm0,%xmm1,%xmm0
  78:	vpsrldq $0x4,%xmm0,%xmm2
  7d:	vpaddd %xmm2,%xmm0,%xmm0
  81:	vmovd  %xmm0,%eax
  85:	je     100 <sum_inl+0x100>
  87:	vzeroupper
  8a:	mov    %rsi,%rcx
  8d:	sub    %rdx,%rcx
  90:	lea    -0x1(%rcx),%r8
  94:	cmp    $0x2,%r8
  98:	jbe    e0 <sum_inl+0xe0>
  9a:	vmovdqu (%rdi,%rdx,4),%xmm4
  9f:	mov    %rcx,%r8
  a2:	and    $0xfffffffffffffffc,%r8
  a6:	vpmulld %xmm4,%xmm4,%xmm0
  ab:	add    %r8,%rdx
  ae:	and    $0x3,%ecx
  b1:	vpaddd %xmm1,%xmm0,%xmm0
  b5:	vpsrldq $0x8,%xmm0,%xmm1
  ba:	vpaddd %xmm1,%xmm0,%xmm0
  be:	vpsrldq $0x4,%xmm0,%xmm1
  c3:	vpaddd %xmm1,%xmm0,%xmm0
  c7:	vmovd  %xmm0,%eax
  cb:	je     fa <sum_inl+0xfa>
  cd:	data16 cs nopw 0x0(%rax,%rax,1)
  d8:	nopl   0x0(%rax,%rax,1)
  e0:	mov    (%rdi,%rdx,4),%ecx
  e3:	add    $0x1,%rdx
  e7:	imul   %ecx,%ecx
  ea:	add    %ecx,%eax
  ec:	cmp    %rsi,%rdx
  ef:	jb     e0 <sum_inl+0xe0>
  f1:	ret

===== sum_ext (-O2 -march=native -ftree-vectorize) =====
0000000000000140 <sum_ext>:
 140:	endbr64
 144:	push   %r13
 146:	push   %r12
 148:	push   %rbp
 149:	push   %rbx
 14a:	sub    $0x8,%rsp
 14e:	test   %rsi,%rsi
 151:	je     188 <sum_ext+0x48>
 153:	mov    %rdi,%r13
 156:	mov    %rsi,%r12
 159:	xor    %ebx,%ebx
 15b:	xor    %ebp,%ebp
 15d:	nopl   (%rax)
 160:	mov    0x0(%r13,%rbx,4),%edi
 165:	add    $0x1,%rbx
 169:	call   16e <sum_ext+0x2e>
 16e:	add    %eax,%ebp
 170:	cmp    %rbx,%r12
 173:	jne    160 <sum_ext+0x20>
 175:	add    $0x8,%rsp
 179:	mov    %ebp,%eax
 17b:	pop    %rbx
 17c:	pop    %rbp
 17d:	pop    %r12
 17f:	pop    %r13
 181:	ret
