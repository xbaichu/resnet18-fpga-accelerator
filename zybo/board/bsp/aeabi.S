// The ARM ABI returns the quotient in r0:r1 and the remainder in r2:r3.
.syntax unified
.arm
.text
.align 2
.global __aeabi_uldivmod
.type __aeabi_uldivmod, %function
__aeabi_uldivmod:
    push {r4, lr}
    sub sp, sp, #16
    add r4, sp, #8
    str r4, [sp]
    bl divide64
    ldrd r2, r3, [sp, #8]
    add sp, sp, #16
    pop {r4, pc}
