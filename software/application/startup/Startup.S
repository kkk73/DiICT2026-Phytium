/* Project-owned minimal ARMv6-M startup for the DiICT2026 SoC. */
    .syntax unified
    .cpu cortex-m0
    .thumb

    .section .isr_vector, "a", %progbits
    .align 2
    .global __isr_vector
__isr_vector:
    .word _estack
    .word Reset_Handler
    .word NMI_Handler
    .word HardFault_Handler
    .word 0
    .word 0
    .word 0
    .word 0
    .word 0
    .word 0
    .word 0
    .word SVC_Handler
    .word 0
    .word 0
    .word PendSV_Handler
    .word SysTick_Handler

    /* External IRQ 0..31. */
    .word UART0_RX_IRQHandler
    .word UART0_TX_IRQHandler
    .word IRQ2_IRQHandler
    .word IRQ3_IRQHandler
    .word IRQ4_IRQHandler
    .word IRQ5_IRQHandler
    .word GPIO0_COMB_IRQHandler
    .word GPIO1_COMB_IRQHandler
    .word TIMER0_IRQHandler
    .word TIMER1_IRQHandler
    .word DUALTIMER_IRQHandler
    .word FIR_IRQHandler
    .word UART0_ERR_IRQHandler
    .word IRQ13_IRQHandler
    .word IRQ14_IRQHandler
    .word DMA_IRQHandler
    .word IRQ16_IRQHandler
    .word IRQ17_IRQHandler
    .word IRQ18_IRQHandler
    .word IRQ19_IRQHandler
    .word IRQ20_IRQHandler
    .word IRQ21_IRQHandler
    .word IRQ22_IRQHandler
    .word IRQ23_IRQHandler
    .word IRQ24_IRQHandler
    .word IRQ25_IRQHandler
    .word IRQ26_IRQHandler
    .word IRQ27_IRQHandler
    .word IRQ28_IRQHandler
    .word IRQ29_IRQHandler
    .word IRQ30_IRQHandler
    .word IRQ31_IRQHandler
    .size __isr_vector, . - __isr_vector

    .section .text.Reset_Handler, "ax", %progbits
    .align 2
    .global Reset_Handler
    .type Reset_Handler, %function
    .thumb_func
Reset_Handler:
    ldr r0, =_sidata
    ldr r1, =_sdata
    ldr r2, =_edata
.Lcopy_data:
    cmp r1, r2
    bcs .Lclear_bss_start
    ldr r3, [r0]
    str r3, [r1]
    adds r0, #4
    adds r1, #4
    b .Lcopy_data

.Lclear_bss_start:
    ldr r1, =_sbss
    ldr r2, =_ebss
    movs r3, #0
.Lclear_bss:
    cmp r1, r2
    bcs .Lcall_main
    str r3, [r1]
    adds r1, #4
    b .Lclear_bss

.Lcall_main:
    bl main
.Lhang:
    b .Lhang
    .size Reset_Handler, . - Reset_Handler

    .section .text.Default_Handler, "ax", %progbits
    .align 2
    .type Default_Handler, %function
    .thumb_func
Default_Handler:
    b Default_Handler
    .size Default_Handler, . - Default_Handler

    .macro weak_handler name
    .weak \name
    .thumb_set \name, Default_Handler
    .endm

    weak_handler NMI_Handler
    weak_handler HardFault_Handler
    weak_handler SVC_Handler
    weak_handler PendSV_Handler
    weak_handler SysTick_Handler
    weak_handler UART0_RX_IRQHandler
    weak_handler UART0_TX_IRQHandler
    weak_handler IRQ2_IRQHandler
    weak_handler IRQ3_IRQHandler
    weak_handler IRQ4_IRQHandler
    weak_handler IRQ5_IRQHandler
    weak_handler GPIO0_COMB_IRQHandler
    weak_handler GPIO1_COMB_IRQHandler
    weak_handler TIMER0_IRQHandler
    weak_handler TIMER1_IRQHandler
    weak_handler DUALTIMER_IRQHandler
    weak_handler FIR_IRQHandler
    weak_handler UART0_ERR_IRQHandler
    weak_handler IRQ13_IRQHandler
    weak_handler IRQ14_IRQHandler
    weak_handler DMA_IRQHandler
    weak_handler IRQ16_IRQHandler
    weak_handler IRQ17_IRQHandler
    weak_handler IRQ18_IRQHandler
    weak_handler IRQ19_IRQHandler
    weak_handler IRQ20_IRQHandler
    weak_handler IRQ21_IRQHandler
    weak_handler IRQ22_IRQHandler
    weak_handler IRQ23_IRQHandler
    weak_handler IRQ24_IRQHandler
    weak_handler IRQ25_IRQHandler
    weak_handler IRQ26_IRQHandler
    weak_handler IRQ27_IRQHandler
    weak_handler IRQ28_IRQHandler
    weak_handler IRQ29_IRQHandler
    weak_handler IRQ30_IRQHandler
    weak_handler IRQ31_IRQHandler

    .section .note.GNU-stack, "", %progbits
