#include "argon2.h"

#include <windows.h>

#include <cstring>
#include <memory>
#include <new>
#include <string>

namespace amc_guard_service {
namespace {

// ---- BLAKE2b (RFC 7693) -------------------------------------------------

constexpr uint64_t kIv[8] = {
    0x6a09e667f3bcc908ULL, 0xbb67ae8584caa73bULL, 0x3c6ef372fe94f82bULL,
    0xa54ff53a5f1d36f1ULL, 0x510e527fade682d1ULL, 0x9b05688c2b3e6c1fULL,
    0x1f83d9abfb41bd6bULL, 0x5be0cd19137e2179ULL,
};

constexpr uint8_t kSigma[10][16] = {
    {0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15},
    {14, 10, 4, 8, 9, 15, 13, 6, 1, 12, 0, 2, 11, 7, 5, 3},
    {11, 8, 12, 0, 5, 2, 15, 13, 10, 14, 3, 6, 7, 1, 9, 4},
    {7, 9, 3, 1, 13, 12, 11, 14, 2, 6, 5, 10, 4, 0, 15, 8},
    {9, 0, 5, 7, 2, 4, 10, 15, 14, 1, 11, 12, 6, 8, 3, 13},
    {2, 12, 6, 10, 0, 11, 8, 3, 4, 13, 7, 5, 15, 14, 1, 9},
    {12, 5, 1, 15, 14, 13, 4, 10, 0, 7, 6, 3, 9, 2, 8, 11},
    {13, 11, 7, 14, 12, 1, 3, 9, 5, 0, 15, 4, 8, 6, 2, 10},
    {6, 15, 14, 9, 11, 3, 0, 8, 12, 2, 13, 7, 1, 4, 10, 5},
    {10, 2, 8, 4, 7, 6, 1, 5, 15, 11, 9, 14, 3, 12, 13, 0},
};

inline uint64_t Rotr(uint64_t value, int bits) { return (value >> bits) | (value << (64 - bits)); }

inline uint64_t Load64(const uint8_t* bytes) {
  uint64_t value = 0;
  for (int i = 7; i >= 0; --i) value = (value << 8) | bytes[i];
  return value;
}

inline void Store64(uint8_t* bytes, uint64_t value) {
  for (int i = 0; i < 8; ++i) bytes[i] = static_cast<uint8_t>(value >> (8 * i));
}

inline void Store32(uint8_t* bytes, uint32_t value) {
  for (int i = 0; i < 4; ++i) bytes[i] = static_cast<uint8_t>(value >> (8 * i));
}

class Blake2b {
 public:
  explicit Blake2b(size_t out_length) : out_length_(out_length) {
    for (int i = 0; i < 8; ++i) h_[i] = kIv[i];
    h_[0] ^= 0x01010000ULL ^ static_cast<uint64_t>(out_length);
  }

  void Update(const uint8_t* data, size_t length) {
    while (length > 0) {
      if (buffered_ == 128) {
        counter_ += 128;
        Compress(false);
        buffered_ = 0;
      }
      const size_t take = (128 - buffered_) < length ? (128 - buffered_) : length;
      std::memcpy(buffer_ + buffered_, data, take);
      buffered_ += take;
      data += take;
      length -= take;
    }
  }

  void Update(const std::vector<uint8_t>& data) {
    if (!data.empty()) Update(data.data(), data.size());
  }

  void UpdateLe32(uint32_t value) {
    uint8_t bytes[4];
    Store32(bytes, value);
    Update(bytes, 4);
  }

  void Final(uint8_t* out) {
    counter_ += buffered_;
    std::memset(buffer_ + buffered_, 0, 128 - buffered_);
    Compress(true);
    uint8_t full[64];
    for (int i = 0; i < 8; ++i) Store64(full + 8 * i, h_[i]);
    std::memcpy(out, full, out_length_);
    SecureZeroMemory(full, sizeof(full));
    SecureZeroMemory(buffer_, sizeof(buffer_));
  }

 private:
  static inline void G(uint64_t* v, int a, int b, int c, int d, uint64_t x, uint64_t y) {
    v[a] = v[a] + v[b] + x;
    v[d] = Rotr(v[d] ^ v[a], 32);
    v[c] = v[c] + v[d];
    v[b] = Rotr(v[b] ^ v[c], 24);
    v[a] = v[a] + v[b] + y;
    v[d] = Rotr(v[d] ^ v[a], 16);
    v[c] = v[c] + v[d];
    v[b] = Rotr(v[b] ^ v[c], 63);
  }

  void Compress(bool last) {
    uint64_t m[16];
    uint64_t v[16];
    for (int i = 0; i < 16; ++i) m[i] = Load64(buffer_ + 8 * i);
    for (int i = 0; i < 8; ++i) {
      v[i] = h_[i];
      v[i + 8] = kIv[i];
    }
    v[12] ^= counter_;
    if (last) v[14] = ~v[14];
    for (int round = 0; round < 12; ++round) {
      const uint8_t* s = kSigma[round % 10];
      G(v, 0, 4, 8, 12, m[s[0]], m[s[1]]);
      G(v, 1, 5, 9, 13, m[s[2]], m[s[3]]);
      G(v, 2, 6, 10, 14, m[s[4]], m[s[5]]);
      G(v, 3, 7, 11, 15, m[s[6]], m[s[7]]);
      G(v, 0, 5, 10, 15, m[s[8]], m[s[9]]);
      G(v, 1, 6, 11, 12, m[s[10]], m[s[11]]);
      G(v, 2, 7, 8, 13, m[s[12]], m[s[13]]);
      G(v, 3, 4, 9, 14, m[s[14]], m[s[15]]);
    }
    for (int i = 0; i < 8; ++i) h_[i] ^= v[i] ^ v[i + 8];
  }

  uint64_t h_[8];
  // Inputs here never reach 2^64 bytes, so the high counter word stays 0.
  uint64_t counter_ = 0;
  uint8_t buffer_[128] = {};
  size_t buffered_ = 0;
  size_t out_length_;
};

void Blake2bOnce(const uint8_t* in, size_t in_length, uint8_t* out, size_t out_length) {
  Blake2b hash(out_length);
  hash.Update(in, in_length);
  hash.Final(out);
}

// H' from RFC 9106 section 3.3: BLAKE2b stretched to any output length.
void HashLong(const uint8_t* in, size_t in_length, uint8_t* out, size_t out_length) {
  if (out_length <= 64) {
    Blake2b hash(out_length);
    hash.UpdateLe32(static_cast<uint32_t>(out_length));
    hash.Update(in, in_length);
    hash.Final(out);
    return;
  }
  uint8_t v[64];
  {
    Blake2b hash(64);
    hash.UpdateLe32(static_cast<uint32_t>(out_length));
    hash.Update(in, in_length);
    hash.Final(v);
  }
  std::memcpy(out, v, 32);
  out += 32;
  size_t remaining = out_length - 32;
  while (remaining > 64) {
    uint8_t next[64];
    Blake2bOnce(v, 64, next, 64);
    std::memcpy(v, next, 64);
    std::memcpy(out, v, 32);
    out += 32;
    remaining -= 32;
  }
  uint8_t last[64];
  Blake2bOnce(v, 64, last, remaining);
  std::memcpy(out, last, remaining);
  SecureZeroMemory(v, sizeof(v));
  SecureZeroMemory(last, sizeof(last));
}

// ---- Argon2 -------------------------------------------------------------

constexpr uint32_t kSyncPoints = 4;
constexpr uint32_t kVersion = 0x13;
constexpr uint32_t kTypeId = 2;  // Argon2id
constexpr uint32_t kAddressesInBlock = 128;

struct Block {
  uint64_t v[128];
};

inline uint64_t BlaMka(uint64_t x, uint64_t y) {
  const uint64_t mask = 0xFFFFFFFFULL;
  return x + y + 2 * (x & mask) * (y & mask);
}

inline void GB(uint64_t& a, uint64_t& b, uint64_t& c, uint64_t& d) {
  a = BlaMka(a, b);
  d = Rotr(d ^ a, 32);
  c = BlaMka(c, d);
  b = Rotr(b ^ c, 24);
  a = BlaMka(a, b);
  d = Rotr(d ^ a, 16);
  c = BlaMka(c, d);
  b = Rotr(b ^ c, 63);
}

inline void Round(uint64_t& v0, uint64_t& v1, uint64_t& v2, uint64_t& v3, uint64_t& v4,
                  uint64_t& v5, uint64_t& v6, uint64_t& v7, uint64_t& v8, uint64_t& v9,
                  uint64_t& v10, uint64_t& v11, uint64_t& v12, uint64_t& v13, uint64_t& v14,
                  uint64_t& v15) {
  GB(v0, v4, v8, v12);
  GB(v1, v5, v9, v13);
  GB(v2, v6, v10, v14);
  GB(v3, v7, v11, v15);
  GB(v0, v5, v10, v15);
  GB(v1, v6, v11, v12);
  GB(v2, v7, v8, v13);
  GB(v3, v4, v9, v14);
}

// next = P(prev ^ ref) ^ prev ^ ref, xored into next's old contents when
// |with_xor| (every pass after the first, version 1.3).
void FillBlock(const Block& prev, const Block& ref, Block* next, bool with_xor) {
  Block r;
  Block tmp;
  for (int i = 0; i < 128; ++i) r.v[i] = ref.v[i] ^ prev.v[i];
  tmp = r;
  if (with_xor) {
    for (int i = 0; i < 128; ++i) tmp.v[i] ^= next->v[i];
  }
  uint64_t* v = r.v;
  for (int i = 0; i < 8; ++i) {
    uint64_t* q = v + 16 * i;
    Round(q[0], q[1], q[2], q[3], q[4], q[5], q[6], q[7], q[8], q[9], q[10], q[11], q[12],
          q[13], q[14], q[15]);
  }
  for (int i = 0; i < 8; ++i) {
    Round(v[2 * i], v[2 * i + 1], v[2 * i + 16], v[2 * i + 17], v[2 * i + 32], v[2 * i + 33],
          v[2 * i + 48], v[2 * i + 49], v[2 * i + 64], v[2 * i + 65], v[2 * i + 80],
          v[2 * i + 81], v[2 * i + 96], v[2 * i + 97], v[2 * i + 112], v[2 * i + 113]);
  }
  for (int i = 0; i < 128; ++i) next->v[i] = tmp.v[i] ^ r.v[i];
}

void NextAddresses(Block* address, Block* input, const Block& zero) {
  input->v[6]++;
  FillBlock(zero, *input, address, false);
  const Block copy = *address;
  FillBlock(zero, copy, address, false);
}

struct Instance {
  Block* memory = nullptr;
  uint32_t passes = 0;
  uint32_t memory_blocks = 0;
  uint32_t segment_length = 0;
  uint32_t lane_length = 0;
  uint32_t lanes = 0;
};

uint32_t IndexAlpha(const Instance& in, uint32_t pass, uint32_t slice, uint32_t index,
                    uint32_t pseudo_rand, bool same_lane) {
  uint32_t area = 0;
  if (pass == 0) {
    if (slice == 0) {
      area = index - 1;
    } else if (same_lane) {
      area = slice * in.segment_length + index - 1;
    } else {
      area = slice * in.segment_length + (index == 0 ? static_cast<uint32_t>(-1) : 0);
    }
  } else if (same_lane) {
    area = in.lane_length - in.segment_length + index - 1;
  } else {
    area = in.lane_length - in.segment_length + (index == 0 ? static_cast<uint32_t>(-1) : 0);
  }
  uint64_t relative = pseudo_rand;
  relative = (relative * relative) >> 32;
  relative = area - 1 - ((static_cast<uint64_t>(area) * relative) >> 32);
  uint32_t start = 0;
  if (pass != 0) start = (slice == kSyncPoints - 1) ? 0 : (slice + 1) * in.segment_length;
  return static_cast<uint32_t>((start + relative) % in.lane_length);
}

void FillSegment(const Instance& in, uint32_t pass, uint32_t lane, uint32_t slice) {
  const bool independent = pass == 0 && slice < kSyncPoints / 2;
  Block address{};
  Block input{};
  Block zero{};
  if (independent) {
    input.v[0] = pass;
    input.v[1] = lane;
    input.v[2] = slice;
    input.v[3] = in.memory_blocks;
    input.v[4] = in.passes;
    input.v[5] = kTypeId;
  }
  uint32_t start = 0;
  if (pass == 0 && slice == 0) {
    start = 2;
    if (independent) NextAddresses(&address, &input, zero);
  }
  uint32_t current = lane * in.lane_length + slice * in.segment_length + start;
  uint32_t previous = (current % in.lane_length == 0) ? current + in.lane_length - 1 : current - 1;
  for (uint32_t i = start; i < in.segment_length; ++i, ++current, ++previous) {
    if (current % in.lane_length == 1) previous = current - 1;
    uint64_t pseudo_rand = 0;
    if (independent) {
      if (i % kAddressesInBlock == 0) NextAddresses(&address, &input, zero);
      pseudo_rand = address.v[i % kAddressesInBlock];
    } else {
      pseudo_rand = in.memory[previous].v[0];
    }
    uint32_t ref_lane = static_cast<uint32_t>((pseudo_rand >> 32) % in.lanes);
    if (pass == 0 && slice == 0) ref_lane = lane;
    const uint32_t ref_index = IndexAlpha(in, pass, slice, i,
                                          static_cast<uint32_t>(pseudo_rand & 0xFFFFFFFFULL),
                                          ref_lane == lane);
    const Block& ref = in.memory[static_cast<size_t>(in.lane_length) * ref_lane + ref_index];
    FillBlock(in.memory[previous], ref, &in.memory[current], pass != 0);
  }
}

void BlockFromBytes(const uint8_t* bytes, Block* block) {
  for (int i = 0; i < 128; ++i) block->v[i] = Load64(bytes + 8 * i);
}

std::vector<uint8_t> FromHex(const char* hex) {
  std::vector<uint8_t> out;
  for (size_t i = 0; hex[i] && hex[i + 1]; i += 2) {
    auto nibble = [](char c) -> uint8_t {
      if (c >= '0' && c <= '9') return static_cast<uint8_t>(c - '0');
      if (c >= 'a' && c <= 'f') return static_cast<uint8_t>(c - 'a' + 10);
      return static_cast<uint8_t>(c - 'A' + 10);
    };
    out.push_back(static_cast<uint8_t>((nibble(hex[i]) << 4) | nibble(hex[i + 1])));
  }
  return out;
}

}  // namespace

bool Argon2id(const std::vector<uint8_t>& password, const std::vector<uint8_t>& salt,
              const Argon2Params& params, size_t tag_length, std::vector<uint8_t>* tag,
              const std::vector<uint8_t>& secret, const std::vector<uint8_t>& ad) {
  const uint32_t lanes = params.parallelism;
  // The same bounds AMC's SafeKdfParams accepts, so a hash AMC made always
  // verifies here and nothing larger can make the service allocate gigabytes.
  if (lanes < 1 || lanes > 16 || params.iterations < 1 || params.iterations > 20 ||
      params.memory_kib < 8 || params.memory_kib > 1024 * 1024 || tag_length < 4 ||
      tag_length > 1024 || salt.size() < 8) {
    return false;
  }
  uint32_t memory_blocks = params.memory_kib;
  if (memory_blocks < 2 * kSyncPoints * lanes) memory_blocks = 2 * kSyncPoints * lanes;
  const uint32_t segment_length = memory_blocks / (lanes * kSyncPoints);
  memory_blocks = segment_length * lanes * kSyncPoints;

  std::unique_ptr<Block[]> memory(new (std::nothrow) Block[memory_blocks]);
  if (!memory) return false;

  Instance in;
  in.memory = memory.get();
  in.passes = params.iterations;
  in.memory_blocks = memory_blocks;
  in.segment_length = segment_length;
  in.lane_length = segment_length * kSyncPoints;
  in.lanes = lanes;

  uint8_t h0[72];
  {
    Blake2b hash(64);
    hash.UpdateLe32(lanes);
    hash.UpdateLe32(static_cast<uint32_t>(tag_length));
    hash.UpdateLe32(params.memory_kib);
    hash.UpdateLe32(params.iterations);
    hash.UpdateLe32(kVersion);
    hash.UpdateLe32(kTypeId);
    hash.UpdateLe32(static_cast<uint32_t>(password.size()));
    hash.Update(password);
    hash.UpdateLe32(static_cast<uint32_t>(salt.size()));
    hash.Update(salt);
    hash.UpdateLe32(static_cast<uint32_t>(secret.size()));
    hash.Update(secret);
    hash.UpdateLe32(static_cast<uint32_t>(ad.size()));
    hash.Update(ad);
    hash.Final(h0);
  }

  uint8_t block_bytes[1024];
  for (uint32_t lane = 0; lane < lanes; ++lane) {
    for (uint32_t column = 0; column < 2; ++column) {
      Store32(h0 + 64, column);
      Store32(h0 + 68, lane);
      HashLong(h0, sizeof(h0), block_bytes, sizeof(block_bytes));
      BlockFromBytes(block_bytes, &memory[static_cast<size_t>(lane) * in.lane_length + column]);
    }
  }

  for (uint32_t pass = 0; pass < in.passes; ++pass) {
    for (uint32_t slice = 0; slice < kSyncPoints; ++slice) {
      for (uint32_t lane = 0; lane < lanes; ++lane) FillSegment(in, pass, lane, slice);
    }
  }

  Block final_block = memory[in.lane_length - 1];
  for (uint32_t lane = 1; lane < lanes; ++lane) {
    const Block& last = memory[static_cast<size_t>(lane) * in.lane_length + in.lane_length - 1];
    for (int i = 0; i < 128; ++i) final_block.v[i] ^= last.v[i];
  }
  for (int i = 0; i < 128; ++i) Store64(block_bytes + 8 * i, final_block.v[i]);
  tag->assign(tag_length, 0);
  HashLong(block_bytes, sizeof(block_bytes), tag->data(), tag_length);

  SecureZeroMemory(memory.get(), sizeof(Block) * memory_blocks);
  SecureZeroMemory(block_bytes, sizeof(block_bytes));
  SecureZeroMemory(h0, sizeof(h0));
  SecureZeroMemory(&final_block, sizeof(final_block));
  return true;
}

bool Argon2SelfTest(bool full) {
  // BLAKE2b-512("abc"), RFC 7693 appendix A.
  {
    const uint8_t abc[3] = {'a', 'b', 'c'};
    uint8_t out[64];
    Blake2bOnce(abc, 3, out, 64);
    const auto expected = FromHex(
        "ba80a53f981c4d0d6a2797b69f12f6e94c212f14685ac4b74b12bb6fdbffa2d1"
        "7d87c5392aab792dc252d5de4533cc9518d38aa8dbf1925ab92386edd4009923");
    if (std::memcmp(out, expected.data(), 64) != 0) return false;
  }
  // RFC 9106 section 5.3 (Argon2id, m=32, t=3, p=4, with secret and ad).
  {
    std::vector<uint8_t> tag;
    Argon2Params params;
    params.memory_kib = 32;
    params.iterations = 3;
    params.parallelism = 4;
    if (!Argon2id(std::vector<uint8_t>(32, 0x01), std::vector<uint8_t>(16, 0x02), params, 32,
                  &tag, std::vector<uint8_t>(8, 0x03), std::vector<uint8_t>(12, 0x04))) {
      return false;
    }
    if (tag != FromHex("0d640df58d78766c08c037a34a8b53c9d01ef0452d75b65eb52520e96b01e659")) {
      return false;
    }
  }
  // Pinned against AMC's Dart Argon2id (package:cryptography), salt 00..0f;
  // test/app_guard_service_client_test.dart checks the same values.
  const std::vector<uint8_t> salt = FromHex("000102030405060708090a0b0c0d0e0f");
  auto check = [&](const char* password, uint32_t memory, uint32_t passes, const char* hex) {
    std::vector<uint8_t> tag;
    Argon2Params params;
    params.memory_kib = memory;
    params.iterations = passes;
    params.parallelism = 1;
    const std::string text(password);
    return Argon2id(std::vector<uint8_t>(text.begin(), text.end()), salt, params, 32, &tag) &&
           tag == FromHex(hex);
  };
  if (!check("2468", 64, 2, "5e4693e7bdf87f22936aaad8ace098e355175796f6cdfaceb5e41a347fcae938"))
    return false;
  // "mat khau" with Vietnamese marks, as UTF-8.
  if (!check("m\xE1\xBA\xADt kh\xE1\xBA\xA9u", 64, 2,
             "60053471f05f56c2ead469678be260f3cd3f5f9f3a31b19aca8e191627be3ebf"))
    return false;
  // SafeKdfParams.standard: 64 MiB, 3 passes. About a third of a second.
  if (full && !check("2468", 65536, 3,
                     "0d7ca8c93f53044ae3266257c20eb3236e51d9d13970c3a669de63f1f4883aff"))
    return false;
  return true;
}

}  // namespace amc_guard_service
