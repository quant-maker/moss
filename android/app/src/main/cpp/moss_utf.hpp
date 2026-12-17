#ifndef MOSS_UTF_HPP
#define MOSS_UTF_HPP

#include <codecvt>
#include <locale>
#include <string>

namespace moss {

inline std::string toUtf8(const std::u16string& text) {
  std::wstring_convert<std::codecvt_utf8_utf16<char16_t>, char16_t> converter;
  return converter.to_bytes(text.data(), text.data() + text.size());
}

inline std::u16string toUtf16(const std::string& text) {
  std::wstring_convert<std::codecvt_utf8_utf16<char16_t>, char16_t> converter;
  return converter.from_bytes(text.data(), text.data() + text.size());
}

}  // namespace moss

#endif  // MOSS_UTF_HPP
