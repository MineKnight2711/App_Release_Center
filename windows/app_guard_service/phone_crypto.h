#ifndef AMC_APP_GUARD_SERVICE_PHONE_CRYPTO_H_
#define AMC_APP_GUARD_SERVICE_PHONE_CRYPTO_H_

#include <cstdint>
#include <string>
#include <vector>

namespace amc_guard_service {

// Phase 2C: a phone answers a frozen app with an ECDSA P-256 signature over
// a challenge this service issued. The phone's public key reaches the
// service only through `configure`, which needs the App Guard password; the
// service never holds anything secret of the phone's.

// Unpadded base64url, the alphabet the phone and the relay use.
std::string Base64UrlEncode(const std::vector<uint8_t>& bytes);
// Returns false on anything that is not unpadded base64url.
bool Base64UrlDecode(const std::string& text, std::vector<uint8_t>* bytes);

bool Sha256(const std::vector<uint8_t>& data, std::vector<uint8_t>* digest);

// Hex of the first 8 bytes of SHA-256 over the uncompressed key (65 bytes),
// as appGuardKeyId in Dart.
std::string PhoneKeyId(const std::vector<uint8_t>& public_key);

// Whether |signature| (r||s, 64 bytes) over |message| verifies under the
// uncompressed P-256 |public_key| (0x04 || X || Y). Windows' CNG does the
// curve arithmetic.
bool VerifyP256(const std::vector<uint8_t>& public_key, const std::string& message,
                const std::vector<uint8_t>& signature);

// The text a phone signs; the same lines AppGuardPhoneDecision.signedText
// joins in Dart.
std::string PhoneDecisionText(const std::string& decision, int64_t hold_id,
                              const std::string& challenge, int64_t expires_ms,
                              const std::string& key_id);

// A signature made by the Dart code, verified here, and the same signature
// with one bit flipped, refused.
bool PhoneCryptoSelfTest(bool verbose);

}  // namespace amc_guard_service

#endif  // AMC_APP_GUARD_SERVICE_PHONE_CRYPTO_H_
