// Both processes independently sample these four-byte, NUL-terminated SMC keys.
pub const TEMPERATURES: [&[u8; 5]; 16] = [
    b"TCMb\0", b"TCMz\0", b"Te05\0", b"Te0S\0", b"Tp01\0", b"Tp05\0", b"Tp09\0", b"Tp0D\0",
    b"Tp0b\0", b"Tp0e\0", b"Tg05\0", b"Tg0S\0", b"Tg0L\0", b"Tg0e\0", b"Tg1U\0", b"Tg1k\0",
];
