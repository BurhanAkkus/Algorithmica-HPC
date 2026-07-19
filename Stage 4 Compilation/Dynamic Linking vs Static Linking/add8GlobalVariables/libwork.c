long globalVariable1 = 1L;
long globalVariable2 = 1L;
long globalVariable3 = 1L;
long globalVariable4 = 1L;
long globalVariable5 = 1L;
long globalVariable6 = 1L;
long globalVariable7 = 1L;
long globalVariable8 = 1L;

__attribute__((noinline))
long work(long acc){
    return acc + globalVariable1 + globalVariable2 + globalVariable3 + 
    globalVariable4 + globalVariable5 + globalVariable6 + globalVariable7 + globalVariable8;
}