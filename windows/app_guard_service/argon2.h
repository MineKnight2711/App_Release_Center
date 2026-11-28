#ifndef AMC_APP_GUARD_SERVICE_ARGON2_H_
#define AMC_APP_GUARD_SERVICE_ARGON2_H_

#include <cstddef>
#include <cstdint>
#include <vector>

namespace amc_guard_service {

// Argon2id, version 1.3 (RFC 9106), the same function AMC's Dart side uses
// through package:cryptography for the App Guard and Safe passwords.
struct Argon2Params {
  uint32_t memory_kib = 65536;
  uint32_t iterations = 3;
  uint32_t parallelism = 1;
};

// Returns false for parameters out of range or when the memory cannot be
// allocated. |secret| and |ad| may be empty (AMC never sets them; the RFC
// test vector does).
bool Argon2id(const std::vector<uint8_t>& password, const std::vector<uint8_t>& salt,
              const Argon2Params& params, size_t tag_length, std::vector<uint8_t>* tag,
              const std::vector<uint8_t>& secret = {}, const std::vector<uint8_t>& ad = {});

// RFC 9106 section 5.3 vector plus vectors pinned against AMC's Dart
// implementation. |full| adds the 64 MiB standard-cost vector (about 0.3 s).
// Used by --self-test and, without |full|, by the service at start.
bool Argon2SelfTest(bool full);

}  // namespace amc_guard_service

#endif  // AMC_APP_GUARD_SERVICE_ARGON2_H_
