// Leaks are not the bug class this integration fuzzes for; ASan's memory-safety
// checks and UBSan stay fully active. Linked into the crawl fuzz binary.
extern "C" int __lsan_is_turned_off() { return 1; }
