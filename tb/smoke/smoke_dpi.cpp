#include <cstdint>

extern "C" {

int smoke_dpi_add(int a, int b) {
    const uint32_t ua = static_cast<uint32_t>(a) & 0xFFFFu;
    const uint32_t ub = static_cast<uint32_t>(b) & 0xFFFFu;
    return static_cast<int>(ua + ub);
}

}
