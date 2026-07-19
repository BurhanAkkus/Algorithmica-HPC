long pad0, pad1, pad2, pad3;   // dead weight — only shifts globalVariable's address
long globalVariable = 1;

__attribute__((noinline))
long work(long acc){
    globalVariable += acc;
    return globalVariable;
}