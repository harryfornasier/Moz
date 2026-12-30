// What dylib1.o of the Mac SDK brings: the way to ask dyld for its functions.
// dyld fills in the second pointer when it loads the program.
    .section __DATA,__dyld,regular
    .p2align 3
    .quad 0
lookup:
    .quad 0
    .text
    .private_extern __dyld_func_lookup
    .globl __dyld_func_lookup
__dyld_func_lookup:
    jmpq *lookup(%rip)
