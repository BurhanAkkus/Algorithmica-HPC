===== sum_inl (-O2 -march=native) =====
0000000000000000 <sum_inl>:
   0:	endbr64
   4:	test   %rsi,%rsi
   7:	je     38 <sum_inl+0x38>
   9:	lea    (%rdi,%rsi,4),%rcx
   d:	xor    %edx,%edx
   f:	data16 cs nopw 0x0(%rax,%rax,1)
  1a:	nopw   0x0(%rax,%rax,1)
  20:	mov    (%rdi),%eax
  22:	add    $0x4,%rdi
  26:	imul   %eax,%eax
  29:	add    %eax,%edx
  2b:	cmp    %rdi,%rcx
  2e:	jne    20 <sum_inl+0x20>
  30:	mov    %edx,%eax
  32:	ret

===== sum_ext (-O2 -march=native) =====
0000000000000040 <sum_ext>:
  40:	endbr64
  44:	push   %r13
  46:	push   %r12
  48:	push   %rbp
  49:	push   %rbx
  4a:	sub    $0x8,%rsp
  4e:	test   %rsi,%rsi
  51:	je     88 <sum_ext+0x48>
  53:	mov    %rdi,%r13
  56:	mov    %rsi,%r12
  59:	xor    %ebx,%ebx
  5b:	xor    %ebp,%ebp
  5d:	nopl   (%rax)
  60:	mov    0x0(%r13,%rbx,4),%edi
  65:	add    $0x1,%rbx
  69:	call   6e <sum_ext+0x2e>
  6e:	add    %eax,%ebp
  70:	cmp    %rbx,%r12
  73:	jne    60 <sum_ext+0x20>
  75:	add    $0x8,%rsp
  79:	mov    %ebp,%eax
  7b:	pop    %rbx
  7c:	pop    %rbp
  7d:	pop    %r12
  7f:	pop    %r13
  81:	ret

===== square_ext (extern.o) =====
0000000000000000 <square_ext>:
   0:	endbr64
   4:	imul   %edi,%edi
   7:	mov    %edi,%eax
   9:	ret
