    .section .text.start, "ax", @progbits
    .globl _start
    .type _start, @function

    .option norvc
    .option norelax

_start:
    la sp, __stack_top

    la t0, __bss_start
    la t1, __bss_end

clear_bss:
    bgeu t0, t1, enter_main
    sw zero, 0(t0)
    addi t0, t0, 4
    j clear_bss

enter_main:
    call main

finished:
    j finished

    .size _start, . - _start
