#ifndef AMC_APP_GUARD_SERVICE_JSON_H_
#define AMC_APP_GUARD_SERVICE_JSON_H_

#include <cstdint>
#include <string>
#include <utility>
#include <vector>

namespace amc_guard_service {

// A small JSON value: enough for the pipe protocol and the settings files.
// Whole numbers stay 64-bit integers, so process creation times (FILETIME
// ticks, about 1.3e17) survive a round trip exactly.
class Json {
 public:
  enum class Type { kNull, kBool, kInt, kDouble, kString, kArray, kObject };

  Json() = default;
  Json(std::nullptr_t) {}
  Json(bool value) : type_(Type::kBool), bool_(value) {}
  Json(int value) : type_(Type::kInt), int_(value) {}
  Json(int64_t value) : type_(Type::kInt), int_(value) {}
  Json(uint32_t value) : type_(Type::kInt), int_(value) {}
  Json(long value) : type_(Type::kInt), int_(value) {}
  Json(unsigned long value) : type_(Type::kInt), int_(static_cast<int64_t>(value)) {}
  Json(uint64_t value) : type_(Type::kInt), int_(static_cast<int64_t>(value)) {}
  Json(double value) : type_(Type::kDouble), double_(value) {}
  Json(const char* value) : type_(Type::kString), string_(value) {}
  Json(std::string value) : type_(Type::kString), string_(std::move(value)) {}

  static Json Array() {
    Json json;
    json.type_ = Type::kArray;
    return json;
  }
  static Json Object() {
    Json json;
    json.type_ = Type::kObject;
    return json;
  }

  Type type() const { return type_; }
  bool IsNull() const { return type_ == Type::kNull; }
  bool IsBool() const { return type_ == Type::kBool; }
  bool IsNumber() const { return type_ == Type::kInt || type_ == Type::kDouble; }
  bool IsString() const { return type_ == Type::kString; }
  bool IsArray() const { return type_ == Type::kArray; }
  bool IsObject() const { return type_ == Type::kObject; }

  bool AsBool(bool fallback = false) const { return IsBool() ? bool_ : fallback; }
  int64_t AsInt(int64_t fallback = 0) const;
  // Empty when not a string.
  const std::string& AsString() const;

  // Array items; empty for anything else.
  const std::vector<Json>& Items() const;
  void Push(Json value);

  // Object members. A missing key reads as null.
  const Json& operator[](const std::string& key) const;
  bool Has(const std::string& key) const;
  Json& Set(const std::string& key, Json value);
  const std::vector<std::pair<std::string, Json>>& Members() const { return object_; }

  std::string Dump() const;
  // Parses one JSON document. Returns false (and leaves *out null) on any
  // syntax error, trailing garbage or nesting deeper than 64.
  static bool Parse(const std::string& text, Json* out);

 private:
  void DumpTo(std::string* out) const;

  Type type_ = Type::kNull;
  bool bool_ = false;
  int64_t int_ = 0;
  double double_ = 0;
  std::string string_;
  std::vector<Json> array_;
  std::vector<std::pair<std::string, Json>> object_;
};

}  // namespace amc_guard_service

#endif  // AMC_APP_GUARD_SERVICE_JSON_H_
