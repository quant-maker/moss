/// Shared by settings and both platform implementations. The removed Dolphin
/// value is accepted only for migration; its files are never loaded again.
library;

const String kDefaultAsrModel = 'tinyasr';
const Map<String, String> kLocalAsrModels = <String, String>{
  'tinyasr': 'TinyASR 中文 INT4（下载 39 MB）',
  'sensevoice': 'SenseVoice（239 MB）',
};

String normalizeAsrModel(String? kind) =>
    kLocalAsrModels.containsKey(kind) ? kind! : kDefaultAsrModel;

const String kTinyAsrRevision = '0b8ad96c026b90e3d47e20fa2b3d7b0c87a68239';
const List<TinyAsrModelFile> kTinyAsrFiles = <TinyAsrModelFile>[
  TinyAsrModelFile(
    name: 'zh.tzf',
    downloadBytes: 37248428,
    installedBytes: 49852403,
    downloadSha256:
        '533cd1ccf30fc6f4e0308dfa81f80f0323bacc51a927c1850a24e7a8e176bb59',
    installedSha256:
        '77e634e6b16298862169df056b9f279dc9d4fd13f982eccc4f690c86a35e1bdd',
  ),
  TinyAsrModelFile(
    name: 'silero_vad.onnx',
    downloadBytes: 1936861,
    installedBytes: 2204103,
    downloadSha256:
        '4f4fd094f7d05a852d037c5c190c91fd2c0b87047f4f788da63ad7322e7fbc13',
    installedSha256:
        'f6f4407b41e05e277e7f5cfd9b9ae957b1dfe763c6076a934734c0b448e09b31',
  ),
];

class TinyAsrModelFile {
  const TinyAsrModelFile({
    required this.name,
    required this.downloadBytes,
    required this.installedBytes,
    required this.downloadSha256,
    required this.installedSha256,
  });

  final String name;
  final int downloadBytes;
  final int installedBytes;
  final String downloadSha256;
  final String installedSha256;

  List<String> get urls => <String>[
    for (final host in <String>[
      'https://hf-mirror.com',
      'https://huggingface.co',
    ])
      '$host/TelegramMessenger/TinyASR/resolve/$kTinyAsrRevision/models/$name.gz',
    'https://raw.githubusercontent.com/dkaraush/tinyasr/main/models/$name.gz',
    'https://gh-proxy.com/https://raw.githubusercontent.com/dkaraush/tinyasr/main/models/$name.gz',
    'https://ghfile.geekertao.top/https://raw.githubusercontent.com/dkaraush/tinyasr/main/models/$name.gz',
  ];
}
