long pad0=0L, pad1=0L, pad2=0L, pad3=0L;   // dead weight — only shifts globalVariable's address
long globalVariable = 1;

__attribute__((noinline))
long work(long acc){
    pad1 += acc;
    return globalVariable + pad1 + pad2;
}