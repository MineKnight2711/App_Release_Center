#include "phone_crypto.h"

#include <windows.h>
#include <bcrypt.h>

#include <cstdio>

#include "util.h"

namespace amc_guard_service {
namespace {

constexpr char kAlphabet[] =
    "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_";

int Value(char c) {
  if (c >= 'A' && c <= 'Z') return c - 'A';
  if (c >= 'a' && c <= 'z') return c - 'a' + 26;
  if (c >= '0' && c <= '9') return c - '0' + 52;
  if (c == '-') return 62;
  if (c == '_') return 63;
  return -1;
}

bool Succeeded(NTSTATUS status) { return status >= 0; }

}  // namespace

std::string Base64UrlEncode(const std::vector<uint8_t>& bytes) {
  std::string out;
  out.reserve((bytes.size() * 4 + 2) / 3);
  uint32_t buffer = 0;
  int bits = 0;
  for (const uint8_t byte : bytes) {
    buffer = (buffer << 8) | byte;
    bits += 8;
    while (bits >= 6) {
      bits -= 6;
      out.push_back(kAlphabet[(buffer >> bits) & 63]);
    }
  }
  if (bits > 0) out.push_back(kAlphabet[(buffer << (6 - bits)) & 63]);
  return out;
}

bool Base64UrlDecode(const std::string& text, std::vector<uint8_t>* bytes) {
  bytes->clear();
  if (text.size() % 4 == 1) return false;
  uint32_t buffer = 0;
  int bits = 0;
  for (const char c : text) {
    const int value = Value(c);
    if (value < 0) return false;
    buffer = (buffer << 6) | static_cast<uint32_t>(value);
    bits += 6;
    if (bits >= 8) {
      bits -= 8;
      bytes->push_back(static_cast<uint8_t>((buffer >> bits) & 0xFF));
    }
  }
  // Leftover bits must be zero, or two strings would decode the same.
  return (buffer & ((1u << bits) - 1)) == 0;
}

bool Sha256(const std::vector<uint8_t>& data, std::vector<uint8_t>* digest) {
  digest->assign(32, 0);
  return Succeeded(BCryptHash(BCRYPT_SHA256_ALG_HANDLE, nullptr, 0,
                              const_cast<PUCHAR>(data.data()), static_cast<ULONG>(data.size()),
                              digest->data(), 32));
}

std::string PhoneKeyId(const std::vector<uint8_t>& public_key) {
  std::vector<uint8_t> digest;
  if (!Sha256(public_key, &digest)) return {};
  digest.resize(8);
  return HexEncode(digest);
}

bool VerifyP256(const std::vector<uint8_t>& public_key, const std::string& message,
                const std::vector<uint8_t>& signature) {
  if (public_key.size() != 65 || public_key[0] != 0x04 || signature.size() != 64) return false;
  std::vector<uint8_t> blob(sizeof(BCRYPT_ECCKEY_BLOB) + 64);
  auto* header = reinterpret_cast<BCRYPT_ECCKEY_BLOB*>(blob.data());
  header->dwMagic = BCRYPT_ECDSA_PUBLIC_P256_MAGIC;
  header->cbKey = 32;
  memcpy(blob.data() + sizeof(BCRYPT_ECCKEY_BLOB), public_key.data() + 1, 64);

  BCRYPT_KEY_HANDLE key = nullptr;
  if (!Succeeded(BCryptImportKeyPair(BCRYPT_ECDSA_P256_ALG_HANDLE, nullptr, BCRYPT_ECCPUBLIC_BLOB,
                                     &key, blob.data(), static_cast<ULONG>(blob.size()), 0))) {
    // Not a point on the curve, among other things.
    return false;
  }
  std::vector<uint8_t> digest;
  const std::vector<uint8_t> bytes(message.begin(), message.end());
  bool ok = Sha256(bytes, &digest);
  if (ok) {
    ok = Succeeded(BCryptVerifySignature(key, nullptr, digest.data(), 32,
                                         const_cast<PUCHAR>(signature.data()), 64, 0));
  }
  BCryptDestroyKey(key);
  return ok;
}

std::string PhoneDecisionText(const std::string& decision, int64_t hold_id,
                              const std::string& challenge, int64_t expires_ms,
                              const std::string& key_id) {
  return "amc-app-guard-decision-v1\n" + decision + "\n" + std::to_string(hold_id) + "\n" +
         challenge + "\n" + std::to_string(expires_ms) + "\n" + key_id;
}

bool PhoneCryptoSelfTest(bool verbose) {
  // Made by AppGuardSigningKey.fromPrivate([1..32]).sign in Dart, and
  // checked with Node's crypto.verify (ieee-p1363) as a third opinion.
  const char* kPublic =
      "BFFcPW6545a5BNP-yn9U_c0MwemXvzddylFa0KbDtANfRTa-OlDzGPv5pUdZAqIhUCvvDVfgjFOyzApW8X2fk1Q";
  const char* kSignature =
      "5uqxTNDpBQzdhMbYoT3epMmkdOudj2OMmL7TIkaxESoM4CZHe7OvnqKjHDYJN8NHazvGiV1AC2DoTHabg6pqVQ";
  const char* kKeyId = "4269889431e31319";
  const std::string text =
      PhoneDecisionText("approve", 7, "Q2hhbGxlbmdlLWZvci1ob2xkLTctMDEyMzQ1Njc4OWFi",
                        1764300060000LL, kKeyId);

  std::vector<uint8_t> public_key, signature;
  bool ok = Base64UrlDecode(kPublic, &public_key) && Base64UrlDecode(kSignature, &signature);
  ok = ok && Base64UrlEncode(public_key) == kPublic;
  ok = ok && PhoneKeyId(public_key) == kKeyId;
  const bool verified = ok && VerifyP256(public_key, text, signature);
  std::vector<uint8_t> flipped = signature;
  if (!flipped.empty()) flipped[5] ^= 1;
  const bool refused = !VerifyP256(public_key, text, flipped) &&
                       !VerifyP256(public_key, text + "x", signature);
  std::vector<uint8_t> scratch;
  const bool strict = !Base64UrlDecode("AB=", &scratch) && !Base64UrlDecode("AB+/", &scratch) &&
                      !Base64UrlDecode("AR", &scratch);
  ok = ok && verified && refused && strict;
  if (verbose) {
    printf("Phone signature self-test: %s (verify %s, tampered %s, base64url %s)\n",
           ok ? "passed" : "FAILED", verified ? "ok" : "no", refused ? "refused" : "ACCEPTED",
           strict ? "strict" : "LAX");
  }
  return ok;
}

}  // namespace amc_guard_service
