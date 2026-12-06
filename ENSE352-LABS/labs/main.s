;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;
;;; Project: ENSE 352 Term Project - Simon
;;; File:    simon.s
;;; Name : 	 Chiemego Nwokolo
;;; Target:  Nucleo-F103RB (STM32F103RB, Cortex-M3), default 8 MHz clock
;;;
;;; Wiring (ENSE 352 GPIO schematic, Rev 2):
;;;   LED D0 = PA0 (A0)   D1 = PA1 (A1)   D2 = PA4 (A2)   D3 = PB0 (A3)
;;;      pin -> 270 ohm -> LED -> GND   (pin high = on)
;;;   SW0 black = PB4 (D5)   SW1 red  = PB6 (D10)
;;;   SW2 green = PB8 (D15)  SW3 blue = PB9 (D14)
;;;      10k pull-up to 3V3, button to GND   (pressed reads 0)
;;;   Button SWn goes with LED Dn.
;;;
;;; LED patterns are 4-bit numbers: bit 3 = D0, bit 2 = D1,
;;; bit 1 = D2, bit 0 = D3.  So writing a binary number to the LEDs
;;; shows it with D0 as the most significant bit.
;;;
;;; Register convention: every subroutine preserves all registers
;;; except R0, which carries the argument in and the result out.
;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;

	thumb

;;; ---------- Peripheral registers ----------
RCC_APB2ENR	equ	0x40021018
AFIO_MAPR	equ	0x40010004
GPIOA_CRL	equ	0x40010800
GPIOA_BSRR	equ	0x40010810
GPIOB_CRL	equ	0x40010C00
GPIOB_CRH	equ	0x40010C04
GPIOB_IDR	equ	0x40010C08
GPIOB_BSRR	equ	0x40010C10
SYST_CSR	equ	0xE000E010	
SYST_RVR	equ	0xE000E014	
SYST_CVR	equ	0xE000E018	

;;; ---------- LED patterns (4-bit, see header) ----------
LED1		equ	8		; D0 (PA0)
LED2		equ	4		; D1 (PA1)
LED3		equ	2		; D2 (PA4)
LED4		equ	1		; D3 (PB0)
LED_ALL		equ	15

;;; ---------- LED pins ----------
PA_LEDS		equ	((1 :SHL: 0) :OR: (1 :SHL: 1) :OR: (1 :SHL: 4))	
PB_LED		equ	(1 :SHL: 0)					

;;; ---------- Buttons (all on port B) ----------
BTN1		equ	(1 :SHL: 4)
BTN2		equ	(1 :SHL: 6)	
BTN3		equ	(1 :SHL: 8)	
BTN4		equ	(1 :SHL: 9)	
BTN_ALL		equ	(BTN1 :OR: BTN2 :OR: BTN3 :OR: BTN4)

;;; ---------- Game settings (all times in ms) ----------
MAX_ROUNDS	equ	10
TIMEOUT_MS	equ	3000		
SHOW_ON_MS	equ	500		
SHOW_OFF_MS	equ	250		
CYLON_MS	equ	120		
ROUND_PAUSE_MS	equ	800	
FAIL_MS		equ	150		
BLINK_MS	equ	300		
DEBOUNCE_MS	equ	20
NO_BUTTON	equ	0xFF		

;;; ---------- RAM variables ----------
SEQ_ADDR	equ	0x20000000	
RNG_ADDR	equ	0x20000010	

;;; ---------- Vector table ----------
	area	RESET, data, readonly
	export	__Vectors
__Vectors
	dcd	0x20002000		; initial stack pointer
	dcd	Reset_Handler		; reset
	dcd	Default_Handler		; NMI
	dcd	Default_Handler		; HardFault
	align

;;; ---------- Code ----------
	area	mainline, code, readonly
	entry
	export	Reset_Handler


Reset_Handler	proc
	bl	gpio_init
	bl	systick_init

	;; Attract mode: Cylon scan until any button is pressed
	bl	cylon
	bl	wait_release

start_game
	bl	make_sequence
	ldr	r0, =ROUND_PAUSE_MS
	bl	delay_ms
	mov	r4, #1			; round 1

round_loop
	mov	r0, r4
	bl	show_sequence		; show the first R4 LEDs

	mov	r5, #0
input_loop
	cmp	r5, r4
	bhs	round_passed		; whole sequence entered correctly
	ldr	r0, =TIMEOUT_MS
	bl	wait_button_ms		; R0 = button 0..3, or NO_BUTTON
	cmp	r0, #NO_BUTTON
	beq	game_lost		; too slow
	mov	r6, r0
	bl	led_on_index		; light that button's LED...
	bl	wait_release		; ...while it is held
	mov	r0, #0
	bl	leds_set
	ldr	r1, =SEQ_ADDR
	ldrb	r1, [r1, r5]		; the button that was expected
	cmp	r6, r1
	bne	game_lost		; wrong button
	add	r5, r5, #1
	b	input_loop

round_passed
	cmp	r4, #MAX_ROUNDS
	beq	game_won
	add	r4, r4, #1
	ldr	r0, =ROUND_PAUSE_MS
	bl	delay_ms
	b	round_loop

game_won
	bl	win_sequence
	mov	r0, r4			; level achieved = 10
	b	show_result

game_lost
	bl	fail_sequence
	mov	r0, r4			; level achieved = round reached

show_result
	bl	show_binary		; level in binary on the LEDs
	bl	wait_any_button		; hold until any button
	mov	r0, #0
	bl	leds_set
	bl	wait_release
	b	start_game		; new game
	endp

gpio_init
	push	{r0-r2, lr}
	;; Enable clocks for AFIO (bit 0), GPIOA (bit 2) and GPIOB (bit 3)
	ldr	r0, =RCC_APB2ENR
	ldr	r1, [r0]
	orr	r1, r1, #((1 :SHL: 0) :OR: (1 :SHL: 2) :OR: (1 :SHL: 3))
	str	r1, [r0]

	;; PB4 is a JTAG pin after reset. Turn JTAG off (SWD, which the
	;; ST-Link uses, stays on) so PB4 works as a normal GPIO pin.
	ldr	r0, =AFIO_MAPR
	ldr	r1, [r0]
	bic	r1, r1, #(7 :SHL: 24)
	orr	r1, r1, #(2 :SHL: 24)	; SWJ_CFG = 010
	str	r1, [r0]

	;; PA0, PA1, PA4 = output push-pull 2 MHz (field 0x2)
	ldr	r0, =GPIOA_CRL
	ldr	r1, [r0]
	ldr	r2, =0x000F00FF		; clear fields of pins 4, 1, 0
	bic	r1, r1, r2
	ldr	r2, =0x00020022
	orr	r1, r1, r2
	str	r1, [r0]

	;; PB0 = output (0x2); PB4, PB6 = input with pull-up (0x8)
	ldr	r0, =GPIOB_CRL
	ldr	r1, [r0]
	ldr	r2, =0x0F0F000F		; clear fields of pins 6, 4, 0
	bic	r1, r1, r2
	ldr	r2, =0x08080002
	orr	r1, r1, r2
	str	r1, [r0]

	;; PB8, PB9 = input with pull-up (CRH bits 3:0 and 7:4)
	ldr	r0, =GPIOB_CRH
	ldr	r1, [r0]
	bic	r1, r1, #0xFF
	orr	r1, r1, #0x88
	str	r1, [r0]

	;; ODR bit = 1 selects pull-UP on the button pins
	ldr	r0, =GPIOB_BSRR
	ldr	r1, =BTN_ALL
	str	r1, [r0]

	mov	r0, #0
	bl	leds_set		; all LEDs off
	pop	{r0-r2, pc}

systick_init
	push	{r0-r1, lr}
	ldr	r0, =SYST_RVR
	ldr	r1, =7999
	str	r1, [r0]
	ldr	r0, =SYST_CVR
	mov	r1, #0
	str	r1, [r0]
	ldr	r0, =SYST_CSR
	mov	r1, #5			; enable, use processor clock
	str	r1, [r0]
	pop	{r0-r1, pc}

delay_ms
	push	{r0-r2, lr}
	ldr	r1, =SYST_CSR
dm_loop
	cbz	r0, dm_done
dm_tick
	ldr	r2, [r1]
	tst	r2, #0x10000		; COUNTFLAG: set once per ms
	beq	dm_tick
	sub	r0, r0, #1
	b	dm_loop
dm_done
	pop	{r0-r2, pc}

leds_set
	push	{r0-r2, lr}
	;; Port A part: build the PA pin mask from bits 3, 2, 1
	mov	r1, #0
	tst	r0, #LED1
	beq	ls_d1
	orr	r1, r1, #(1 :SHL: 0)	; D0 -> PA0
ls_d1
	tst	r0, #LED2
	beq	ls_d2
	orr	r1, r1, #(1 :SHL: 1)	; D1 -> PA1
ls_d2
	tst	r0, #LED3
	beq	ls_porta
	orr	r1, r1, #(1 :SHL: 4)	; D2 -> PA4
ls_porta
	ldr	r2, =(PA_LEDS :SHL: 16)	; reset all port A LEDs...
	orr	r1, r1, r2		; ...except those set (set wins)
	ldr	r2, =GPIOA_BSRR
	str	r1, [r2]

	;; Port B part: D3 -> PB0 (bit 0 of the pattern)
	and	r1, r0, #LED4		; 1 if D3 should be on
	orr	r1, r1, #(PB_LED :SHL: 16)
	ldr	r2, =GPIOB_BSRR
	str	r1, [r2]
	pop	{r0-r2, pc}

led_on_index
	push	{r0-r1, lr}
	ldr	r1, =led_table
	ldr	r0, [r1, r0, lsl #2]
	bl	leds_set
	pop	{r0-r1, pc}

read_button
	push	{r1-r3, lr}
	ldr	r1, =GPIOB_IDR
	ldr	r1, [r1]
	mvn	r1, r1			; invert: pressed = 1
	ldr	r2, =btn_table
	mov	r0, #0
rb_loop
	ldr	r3, [r2, r0, lsl #2]
	tst	r1, r3
	bne	rb_done			; this button is pressed
	add	r0, r0, #1
	cmp	r0, #4
	blo	rb_loop
	mov	r0, #NO_BUTTON
rb_done
	pop	{r1-r3, pc}

wait_button_ms
	push	{r1-r4, lr}
	mov	r4, r0			; ms remaining
	ldr	r1, =SYST_CSR
wb_loop
	bl	read_button
	cmp	r0, #NO_BUTTON
	bne	wb_done			; button pressed
	cbz	r4, wb_done		; timed out (R0 = NO_BUTTON)
wb_tick
	ldr	r2, [r1]
	tst	r2, #0x10000
	beq	wb_tick
	ldr	r2, =RNG_ADDR
	ldr	r3, [r2]
	add	r3, r3, #1
	str	r3, [r2]
	sub	r4, r4, #1
	b	wb_loop
wb_done
	pop	{r1-r4, pc}

wait_release
	push	{r0, lr}
wr_loop
	bl	read_button
	cmp	r0, #NO_BUTTON
	bne	wr_loop
	ldr	r0, =DEBOUNCE_MS
	bl	delay_ms
	bl	read_button		; still released after 20 ms?
	cmp	r0, #NO_BUTTON
	bne	wr_loop
	pop	{r0, pc}

wait_any_button
	push	{r0, lr}
wa_loop
	ldr	r0, =1000
	bl	wait_button_ms
	cmp	r0, #NO_BUTTON
	beq	wa_loop
	pop	{r0, pc}

cylon
	push	{r0-r2, lr}
	mov	r1, #0			; position 0..3
	mov	r2, #1			; direction (+1 or -1)
cy_loop
	mov	r0, r1
	bl	led_on_index
	ldr	r0, =CYLON_MS
	bl	wait_button_ms
	cmp	r0, #NO_BUTTON
	bne	cy_done			; button pressed -> stop
	add	r1, r1, r2		; move one LED
	cmp	r1, #3
	bne	cy_check0
	mvn	r2, #0			; at the right end: go left (-1)
cy_check0
	cmp	r1, #0
	bne	cy_loop
	mov	r2, #1			; at the left end: go right
	b	cy_loop
cy_done
	mov	r0, #0
	bl	leds_set
	pop	{r0-r2, pc}

make_sequence
	push	{r0-r6, lr}
	ldr	r1, =RNG_ADDR
	ldr	r0, [r1]		; counter value = seed
	ldr	r2, =SYST_CVR
	ldr	r2, [r2]
	eor	r0, r0, r2		; mix in the SysTick count
	ldr	r2, =1664525
	ldr	r3, =1013904223
	ldr	r4, =SEQ_ADDR
	mov	r5, #0
ms_loop
	mla	r0, r0, r2, r3		; x = x * a + c
	lsr	r6, r0, #30		; top 2 bits -> 0..3
	strb	r6, [r4, r5]
	add	r5, r5, #1
	cmp	r5, #MAX_ROUNDS
	blo	ms_loop
	str	r0, [r1]		; save for next game
	pop	{r0-r6, pc}

show_sequence
	push	{r0-r2, lr}
	mov	r1, r0			; how many to show
	mov	r2, #0			; index
ss_loop
	cmp	r2, r1
	bhs	ss_done
	ldr	r0, =SEQ_ADDR
	ldrb	r0, [r0, r2]
	bl	led_on_index
	ldr	r0, =SHOW_ON_MS
	bl	delay_ms
	mov	r0, #0
	bl	leds_set
	ldr	r0, =SHOW_OFF_MS
	bl	delay_ms
	add	r2, r2, #1
	b	ss_loop
ss_done
	pop	{r0-r2, pc}

show_binary
	push	{r0, lr}
	and	r0, r0, #0xF
	bl	leds_set
	pop	{r0, pc}

fail_sequence
	push	{r0-r1, lr}
	mov	r1, #4
fs_loop
	ldr	r0, =(LED1 :OR: LED3)
	bl	leds_set
	ldr	r0, =FAIL_MS
	bl	delay_ms
	ldr	r0, =(LED2 :OR: LED4)
	bl	leds_set
	ldr	r0, =FAIL_MS
	bl	delay_ms
	mov	r0, #0
	bl	leds_set
	ldr	r0, =BLINK_MS
	bl	delay_ms
	subs	r1, r1, #1
	bne	fs_loop
	pop	{r0-r1, pc}

win_sequence
	push	{r0-r1, lr}
	mov	r1, #4
ws_loop
	ldr	r0, =LED_ALL
	bl	leds_set
	ldr	r0, =BLINK_MS
	bl	delay_ms
	mov	r0, #0
	bl	leds_set
	ldr	r0, =BLINK_MS
	bl	delay_ms
	subs	r1, r1, #1
	bne	ws_loop
	pop	{r0-r1, pc}

Default_Handler
	b	Default_Handler

;;; ---------- Lookup tables: index 0..3 -> pin mask ----------
	align
led_table
	dcd	LED1, LED2, LED3, LED4
btn_table
	dcd	BTN1, BTN2, BTN3, BTN4

	align
	end