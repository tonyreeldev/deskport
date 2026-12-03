// SPDX-License-Identifier: GPL-3.0-or-later
// Floating-point std::to_chars for macOS deployment targets before 13.3.
//
// Apple's libc++ ships these overloads only from macOS 13.3, but every
// std::format instantiation references them. scripts/build-macos-host.sh
// compiles the host against a copy of <__configuration/availability.h> that
// treats them as available and links this file, so the executable defines the
// overloads itself and never imports them from the system libc++.
//
// The results follow the std::to_chars contracts for the requested format and
// precision. The plain overloads produce the shortest %g/%e/%f text that reads
// back to the same value, which is what callers rely on (round-tripping), even
// where libc++ would pick a different but equally short spelling.
#include <charconv>
#include <cerrno>
#include <cmath>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <system_error>

namespace {

template <class T> T parse(const char* text);
template <> float parse<float>(const char* text) { return std::strtof(text, nullptr); }
template <> double parse<double>(const char* text) { return std::strtod(text, nullptr); }
template <> long double parse<long double>(const char* text) { return std::strtold(text, nullptr); }

template <class T> constexpr int max_digits();
template <> constexpr int max_digits<float>() { return 9; }
template <> constexpr int max_digits<double>() { return 17; }
template <> constexpr int max_digits<long double>() { return 21; }

std::to_chars_result emit(char* first, char* last, const char* text) {
    const std::size_t length = std::strlen(text);
    if (length > static_cast<std::size_t>(last - first)) return {last, std::errc::value_too_large};
    std::memcpy(first, text, length);
    return {first + length, std::errc{}};
}

// printf's %a writes a "0x" prefix that std::to_chars omits.
void strip_hex_prefix(char* text) {
    char* digits = text + (text[0] == '-' ? 1 : 0);
    if (digits[0] == '0' && (digits[1] == 'x' || digits[1] == 'X')) std::memmove(digits, digits + 2, std::strlen(digits + 2) + 1);
}

template <class T> const char* conversion(std::chars_format format) {
    const bool wide = sizeof(T) > sizeof(double);
    switch (format) {
    case std::chars_format::scientific: return wide ? "%.*Le" : "%.*e";
    case std::chars_format::fixed: return wide ? "%.*Lf" : "%.*f";
    case std::chars_format::hex: return wide ? "%.*La" : "%.*a";
    default: return wide ? "%.*Lg" : "%.*g";
    }
}

template <class T> void print(char* buffer, std::size_t size, const char* spec, int precision, T value) {
    if constexpr (sizeof(T) > sizeof(double)) std::snprintf(buffer, size, spec, precision, static_cast<long double>(value));
    else std::snprintf(buffer, size, spec, precision, static_cast<double>(value));
}

template <class T> std::to_chars_result format_precise(char* first, char* last, T value, std::chars_format format, int precision) {
    if (std::isnan(value)) return emit(first, last, std::signbit(value) ? "-nan" : "nan");
    if (std::isinf(value)) return emit(first, last, value < 0 ? "-inf" : "inf");
    if (precision < 0) precision = 6;
    // Fixed notation of a large value can need hundreds of digits.
    char buffer[5000];
    print(buffer, sizeof(buffer), conversion<T>(format), precision, value);
    if (format == std::chars_format::hex) strip_hex_prefix(buffer);
    return emit(first, last, buffer);
}

template <class T> std::to_chars_result format_shortest(char* first, char* last, T value, std::chars_format format) {
    if (std::isnan(value) || std::isinf(value)) return format_precise(first, last, value, format, 0);
    char buffer[5000];
    if (format == std::chars_format::hex) {
        // "%a" without a precision is exact and therefore the shortest round trip.
        if constexpr (sizeof(T) > sizeof(double)) std::snprintf(buffer, sizeof(buffer), "%La", static_cast<long double>(value));
        else std::snprintf(buffer, sizeof(buffer), "%a", static_cast<double>(value));
        strip_hex_prefix(buffer);
        return emit(first, last, buffer);
    }
    const char* spec = conversion<T>(format);
    // %e and %g count significant digits (minus one for %e); %f counts decimals.
    const int start = format == std::chars_format::fixed ? 0 : (format == std::chars_format::scientific ? 0 : 1);
    const int limit = format == std::chars_format::fixed ? 1100 : max_digits<T>();
    for (int precision = start; precision <= limit; ++precision) {
        print(buffer, sizeof(buffer), spec, precision, value);
        if (parse<T>(buffer) == value) return emit(first, last, buffer);
    }
    return emit(first, last, buffer);
}

} // namespace

namespace std { inline namespace __1 {

to_chars_result to_chars(char* first, char* last, float value) { return format_shortest(first, last, value, chars_format::general); }
to_chars_result to_chars(char* first, char* last, double value) { return format_shortest(first, last, value, chars_format::general); }
to_chars_result to_chars(char* first, char* last, long double value) { return format_shortest(first, last, value, chars_format::general); }
to_chars_result to_chars(char* first, char* last, float value, chars_format format) { return format_shortest(first, last, value, format); }
to_chars_result to_chars(char* first, char* last, double value, chars_format format) { return format_shortest(first, last, value, format); }
to_chars_result to_chars(char* first, char* last, long double value, chars_format format) { return format_shortest(first, last, value, format); }
to_chars_result to_chars(char* first, char* last, float value, chars_format format, int precision) { return format_precise(first, last, value, format, precision); }
to_chars_result to_chars(char* first, char* last, double value, chars_format format, int precision) { return format_precise(first, last, value, format, precision); }
to_chars_result to_chars(char* first, char* last, long double value, chars_format format, int precision) { return format_precise(first, last, value, format, precision); }

}} // namespace std::__1
