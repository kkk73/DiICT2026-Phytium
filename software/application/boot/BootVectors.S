    .syntax unified
    .cpu cortex-m0
    .thumb
    .section .isr_vector,"a",%progbits
    .align 2
    .word _estack
    .word Reset_Handler
    .rept 46
    .word BootException
    .endr
    .section .text.Reset_Handler,"ax",%progbits
    .global Reset_Handler
    .type Reset_Handler,%function
    .thumb_func
Reset_Handler:
    cpsid i
    ldr r0, =0x20003ff4
    movs r1, #0
    str r1, [r0]
    bl BootMain
1:  b 1b
    .size Reset_Handler, .-Reset_Handler
    .global BootJump
    .type BootJump,%function
    .thumb_func
BootJump:
    movs r2, #0
    msr control, r2
    msr msp, r0
    isb
    bx r1
    .size BootJump, .-BootJump
    .type BootException,%function
    .thumb_func
BootException:
    ldr r0, =0x20003ff4
    ldr r1, [r0]
    ldr r0, =0x1000
    cmp r1, r0
    bne 1b
    mrs r0, ipsr
    lsls r0, r0, #2
    ldr r1, [r1, r0]
    bx r1
    .size BootException, .-BootException
    .section .note.GNU-stack,"",%progbits
