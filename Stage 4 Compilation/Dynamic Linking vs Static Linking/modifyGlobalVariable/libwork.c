long globalVariable = 1L;

__attribute__((noinline))
long work(long acc){
    globalVariable += acc; 
    return globalVariable;    
}