import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_onnxruntime/flutter_onnxruntime.dart';

import '../net/gh_mirror.dart';
import '../settings/model_dirs_io.dart';
import 'upscale_plan.dart';

/// 超分时的失败：消息直接给用户看。
class UpscaleException implements Exception {
  UpscaleException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// 模型文件。
///
/// 用 Real-ESRGAN general-x4v3（SRVGGNetCompact，1.2M 参数，约 5 MB）：
/// 不是效果最好的那个（x4plus 是 16.7M、60 多 MB），是手机上跑得动的那个。
class UpscaleModel {
  static const String fileName = 'realesr-general-x4v3.onnx';
  static const String url =
      'https://github.com/quant-maker/moss/releases/download/v0.58.0/$fileName';
  static const int approxBytes = 5000000;

  /// 和 ONNX 里的名字一致。
  static const String inputName = 'image';
  static const String outputName = 'upscaled_image';

  static Future<Directory> _dir() => modelDir('upscale');

  static Future<String> path() async => '${(await _dir()).path}/$fileName';

  static Future<bool> ready() async => File(await path()).exists();

  static Future<int> bytes() async {
    final f = File(await path());
    if (!await f.exists()) return 0;
    return f.length();
  }

  /// 先写 .part 再改名：断网不会留下「看着存在、其实是半个文件」的模型。
  static Future<void> download({void Function(double progress)? onProgress}) async {
    final File target = File(await path());
    if (await target.exists()) {
      onProgress?.call(1);
      return;
    }
    // 模型放在我们自己的 release 上，但主人网络里 github.com 解析不出来，
    // 所以照样要走镜像线路（见 lib/net/gh_mirror.dart）。
    try {
      await downloadWithMirrors(url, target, onProgress: onProgress);
    } on ModelMirrorException catch (e) {
      throw UpscaleException('$e');
    }
  }

  static Future<void> remove() async {
    final File f = File(await path());
    if (await f.exists()) await f.delete();
  }
}

/// 把一张图放大 4 倍，全部在本机算。
class ImageUpscaler {
  static Future<Uint8List> upscale(
    Uint8List bytes, {
    void Function(double progress, int done, int total)? onProgress,
  }) async {
    final String modelPath = await UpscaleModel.path();
    if (!await File(modelPath).exists()) {
      throw UpscaleException('超分模型还没下载');
    }

    // 先看原图多大，决定要不要缩——768 以上的图手机上会等到怀疑人生。
    final ui.ImmutableBuffer probe = await ui.ImmutableBuffer.fromUint8List(bytes);
    final ui.ImageDescriptor desc = await ui.ImageDescriptor.encoded(probe);
    final ({int width, int height}) target = plannedInputSize(desc.width, desc.height);
    probe.dispose();

    final ui.Codec codec = await ui.instantiateImageCodec(
      bytes,
      targetWidth: target.width,
      targetHeight: target.height,
    );
    final ui.FrameInfo frame = await codec.getNextFrame();
    final ui.Image src = frame.image;
    final int sw = src.width;
    final int sh = src.height;
    final ByteData? rawData = await src.toByteData(format: ui.ImageByteFormat.rawRgba);
    src.dispose();
    if (rawData == null) throw UpscaleException('读不出这张图的像素');

    final Uint8List rgba = rawData.buffer.asUint8List(rawData.offsetInBytes, rawData.lengthInBytes);
    final int ow = sw * kUpscaleFactor;
    final int oh = sh * kUpscaleFactor;
    final Uint8List out = Uint8List(ow * oh * 4);
    // 兜底：没被任何块覆盖到的像素用原图放大顶上，宁可不清楚也不要黑块。
    for (var y = 0; y < oh; y++) {
      final int sy = y ~/ kUpscaleFactor;
      for (var x = 0; x < ow; x++) {
        final int si = (sy * sw + (x ~/ kUpscaleFactor)) * 4;
        final int di = (y * ow + x) * 4;
        out[di] = rgba[si];
        out[di + 1] = rgba[si + 1];
        out[di + 2] = rgba[si + 2];
        out[di + 3] = 255;
      }
    }

    final List<int> startsX = tileStarts(sw);
    final List<int> startsY = tileStarts(sh);
    final int total = startsX.length * startsY.length;
    final List<double> weights = tileWeights();
    final int bandRows = kTileSize * kUpscaleFactor; // 512
    final int commitRows = tileStep * kUpscaleFactor; // 448
    final int colsOut = ow * 3;
    final Float32List sum = Float32List(bandRows * colsOut);
    final Float32List wsum = Float32List(bandRows * ow);

    final OnnxRuntime ort = OnnxRuntime();
    final OrtSession session = await ort.createSession(
      modelPath,
      options: OrtSessionOptions(
        providers: <OrtProvider>[OrtProvider.CPU],
        intraOpNumThreads: math.max(1, math.min(4, Platform.numberOfProcessors - 1)),
      ),
    );

    final Float32List tile = Float32List(3 * kTileSize * kTileSize);
    var done = 0;
    var carryRows = 0;

    for (var ty = 0; ty < startsY.length; ty++) {
      final int sy = startsY[ty];
      sum.fillRange(0, sum.length, 0);
      wsum.fillRange(0, wsum.length, 0);

      // 上一带底部的重叠行搬过来继续累加，接缝就只混合一次。
      // 权重也要一起搬：只搬颜色不搬权重，重叠区会被算成「权重 1.5」那种亮线。
      if (carryRows > 0) {
        sum.setRange(0, carryRows * colsOut, sum, commitRows * colsOut);
        wsum.setRange(0, carryRows * ow, wsum, commitRows * ow);
      }

      for (final int sx in startsX) {
        _packTile(rgba, sw, sh, sx, sy, tile);
        final OrtValue input =
            await OrtValue.fromList(tile, <int>[1, 3, kTileSize, kTileSize]);
        final Map<String, OrtValue> outs =
            await session.run(<String, OrtValue>{UpscaleModel.inputName: input});
        final OrtValue? produced = outs[UpscaleModel.outputName];
        if (produced == null) throw UpscaleException('模型没有给出输出');
        final List<dynamic> flat = await produced.asFlattenedList();
        await produced.dispose();
        await input.dispose();
        _accumulate(flat, weights, sum, wsum, sx, sy, ow, colsOut);
        done++;
        onProgress?.call(total == 0 ? 1 : done / total, done, total);
        await Future<void>.delayed(Duration.zero); // 让出主线程，进度条才动
      }

      final bool isLast = ty == startsY.length - 1;
      final int rows = isLast ? bandRows : commitRows;
      _commit(out, sum, wsum, ow, oh, sy, rows, colsOut);
      carryRows = isLast ? 0 : (bandRows - commitRows);
    }

    final ui.Image outImage = await _imageFromRgba(out, ow, oh);
    final ByteData? png = await outImage.toByteData(format: ui.ImageByteFormat.png);
    outImage.dispose();
    if (png == null) throw UpscaleException('生成 PNG 失败');
    return png.buffer.asUint8List(png.offsetInBytes, png.lengthInBytes);
  }

  /// 抠一块 128×128 转成 CHW 的 0..1 浮点（模型要的格式）。
  /// 图比块小的时候按边缘像素重复补，不补黑边。
  static void _packTile(
    Uint8List rgba,
    int sw,
    int sh,
    int sx,
    int sy,
    Float32List tile,
  ) {
    const int plane = kTileSize * kTileSize;
    for (var y = 0; y < kTileSize; y++) {
      final int cy = math.min(sh - 1, sy + y);
      for (var x = 0; x < kTileSize; x++) {
        final int cx = math.min(sw - 1, sx + x);
        final int i = (cy * sw + cx) * 4;
        final int p = y * kTileSize + x;
        tile[p] = rgba[i] / 255.0;
        tile[plane + p] = rgba[i + 1] / 255.0;
        tile[2 * plane + p] = rgba[i + 2] / 255.0;
      }
    }
  }

  /// 把一块 512×512 的输出按权重累加进当前带。
  static void _accumulate(
    List<dynamic> flat,
    List<double> weights,
    Float32List sum,
    Float32List wsum,
    int sx,
    int sy,
    int ow,
    int colsOut,
  ) {
    const int side = kTileSize * kUpscaleFactor; // 512
    const int plane = side * side;
    final int x0 = sx * kUpscaleFactor;
    for (var y = 0; y < side; y++) {
      final double wy = weights[y ~/ kUpscaleFactor];
      final int rowBase = y * colsOut;
      final int chw = y * side;
      for (var x = 0; x < side; x++) {
        final int ox = x0 + x;
        if (ox >= ow) break;
        final double w = wy * weights[x ~/ kUpscaleFactor];
        final int base = rowBase + ox * 3;
        sum[base] += (flat[chw + x] as num).toDouble() * w;
        sum[base + 1] += (flat[plane + chw + x] as num).toDouble() * w;
        sum[base + 2] += (flat[2 * plane + chw + x] as num).toDouble() * w;
        wsum[y * ow + ox] += w;
      }
    }
  }

  static void _commit(
    Uint8List out,
    Float32List sum,
    Float32List wsum,
    int ow,
    int oh,
    int sy,
    int rows,
    int colsOut,
  ) {
    for (var r = 0; r < rows; r++) {
      final int y = sy * kUpscaleFactor + r;
      if (y >= oh) break;
      for (var x = 0; x < ow; x++) {
        final double w = wsum[r * ow + x];
        if (w <= 0) continue;
        final int base = r * colsOut + x * 3;
        final int di = (y * ow + x) * 4;
        out[di] = _toByte(sum[base] / w);
        out[di + 1] = _toByte(sum[base + 1] / w);
        out[di + 2] = _toByte(sum[base + 2] / w);
        out[di + 3] = 255;
      }
    }
  }

  static int _toByte(double v) {
    final int i = (v * 255.0).round();
    return i < 0 ? 0 : (i > 255 ? 255 : i);
  }

  static Future<ui.Image> _imageFromRgba(Uint8List rgba, int w, int h) {
    final Completer<ui.Image> done = Completer<ui.Image>();
    ui.decodeImageFromPixels(rgba, w, h, ui.PixelFormat.rgba8888, done.complete);
    return done.future;
  }
}
