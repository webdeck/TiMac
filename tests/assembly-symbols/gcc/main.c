/* Shows GCC SUM 5050 and counts forever; its names are what the linker map is tested with */
#define VDP_DATA (*(volatile unsigned char *)0x8C00)
#define VDP_ADDRESS (*(volatile unsigned char *)0x8C02)

char title[] = "GCC SUM ";      /* .data, copied to >A000 */
unsigned int total;             /* .bss */
volatile unsigned long ticks;

static __attribute__((noinline)) void move_to(unsigned int address) {
    VDP_ADDRESS = address & 0xff;
    VDP_ADDRESS = (address >> 8) | 0x40;
}

__attribute__((noinline)) void show_text(const char *text) {
    while (*text) VDP_DATA = *text++;
}

__attribute__((noinline)) void show_number(unsigned long number) {
    char digits[11];
    int position = 10;
    digits[10] = 0;
    do {
        digits[--position] = '0' + (int)(number % 10);  /* with -Os, a 32-bit division from libgcc */
        number /= 10;
    } while (number);
    show_text(digits + position);
}

__attribute__((noinline)) unsigned int add_up(unsigned int last) {
    unsigned int sum = 0;
    while (last) sum += last--;
    return sum;
}

int main(void) {
    total = add_up(100);
    move_to(23 * 32 + 2);
    show_text(title);
    show_number(total);
    for (;;) ticks++;
}
