/// Common Vietnamese banks with official NAPAS BINs for VietQR generation.
class VietQrBankOption {
  const VietQrBankOption({
    required this.bin,
    required this.shortName,
    required this.fullName,
  });

  final String bin;
  final String shortName;
  final String fullName;

  static const List<VietQrBankOption> popularBanks = [
    VietQrBankOption(bin: '970422', shortName: 'MB', fullName: 'MB Bank'),
    VietQrBankOption(
      bin: '970436',
      shortName: 'VCB',
      fullName: 'Vietcombank',
    ),
    VietQrBankOption(
      bin: '970407',
      shortName: 'TCB',
      fullName: 'Techcombank',
    ),
    VietQrBankOption(bin: '970416', shortName: 'ACB', fullName: 'ACB'),
    VietQrBankOption(bin: '970423', shortName: 'TPB', fullName: 'TPBank'),
    VietQrBankOption(
      bin: '970415',
      shortName: 'ICB',
      fullName: 'VietinBank',
    ),
    VietQrBankOption(bin: '970418', shortName: 'BIDV', fullName: 'BIDV'),
    VietQrBankOption(bin: '970432', shortName: 'VPB', fullName: 'VPBank'),
    VietQrBankOption(
      bin: '970403',
      shortName: 'STB',
      fullName: 'Sacombank',
    ),
    VietQrBankOption(bin: '970441', shortName: 'VIB', fullName: 'VIB'),
  ];
}

/// Pure-Dart EMVCo / NAPAS VietQR payload builder (QRIBFTTA) with CRC-16/CCITT
/// checksum so Vietnamese banking apps scan and pre-fill bank, account, amount
/// and transfer memo natively without relying on external QR image APIs.
class VietQrBuilder {
  const VietQrBuilder._();

  static String buildPayload({
    required String bankBin,
    required String accountNumber,
    int? amountVnd,
    String? transferMemo,
  }) {
    final cleanBin = bankBin.replaceAll(RegExp(r'\s+'), '');
    final cleanAccount = accountNumber.replaceAll(RegExp(r'\s+'), '');
    if (cleanBin.isEmpty || cleanAccount.isEmpty) return '';

    final beneficiary = _tlv('00', cleanBin) + _tlv('01', cleanAccount);
    final merchantAccountInfo =
        _tlv('00', 'A000000727') +
        _tlv('01', beneficiary) +
        _tlv('02', 'QRIBFTTA');

    final buffer = StringBuffer()
      ..write(_tlv('00', '01')) // Payload Format Indicator
      ..write(_tlv('01', amountVnd != null && amountVnd > 0 ? '12' : '11'))
      ..write(_tlv('38', merchantAccountInfo))
      ..write(_tlv('53', '704')) // Currency: VND
      ..write(
        amountVnd != null && amountVnd > 0
            ? _tlv('54', amountVnd.toString())
            : '',
      )
      ..write(_tlv('58', 'VN'));

    final memo = _sanitizeAscii(transferMemo ?? '');
    if (memo.isNotEmpty) {
      final truncated = memo.length > 50 ? memo.substring(0, 50) : memo;
      buffer.write(_tlv('62', _tlv('08', truncated)));
    }

    final withoutCrc = '${buffer}6304';
    final crc = _crc16CcittFalse(withoutCrc);
    return '$withoutCrc$crc';
  }

  static String _tlv(String id, String value) {
    final len = value.length.toString().padLeft(2, '0');
    return '$id$len$value';
  }

  static String _sanitizeAscii(String raw) {
    return raw
        .trim()
        .replaceAll(RegExp(r'[^A-Za-z0-9 _\-]'), '')
        .replaceAll(RegExp(r'\s+'), ' ');
  }

  static String _crc16CcittFalse(String input) {
    var crc = 0xFFFF;
    for (final unit in input.codeUnits) {
      crc ^= (unit & 0xFF) << 8;
      for (var bit = 0; bit < 8; bit++) {
        if ((crc & 0x8000) != 0) {
          crc = ((crc << 1) ^ 0x1021) & 0xFFFF;
        } else {
          crc = (crc << 1) & 0xFFFF;
        }
      }
    }
    return crc.toRadixString(16).toUpperCase().padLeft(4, '0');
  }
}
