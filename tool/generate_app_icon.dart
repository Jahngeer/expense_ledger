// Generates the Expense Ledger launcher artwork in pure Dart.
//
// Run from the project root:
//   dart run tool/generate_app_icon.dart
//
// Outputs:
//   assets/icon/app_icon.png             (1024x1024 full icon)
//   assets/icon/app_icon_background.png  (1024x1024 background only)
//   assets/icon/app_icon_foreground.png  (1024x1024 transparent foreground)
//   assets/icon/app_icon_web.png         (1024x1024 padded web/maskable icon)
//
// Every shape is rasterised from a signed-distance field, which gives clean
// anti-aliased edges and soft shadows without any native image tooling.

import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:image/image.dart' as img;

const int _size = 1024;

/// Brand palette shared with the Flutter app.
const int _teal = 0x006D77;
const int _tealBright = 0x009AA8;
const int _indigo = 0x2C3A8C;
const int _aquaGlow = 0x7FE9F2;
const int _blueGlow = 0x6B7CFF;

/// Visual centre of the logo artwork in design coordinates.
const double _logoCenterX = 522;
const double _logoCenterY = 527;

// Wallet geometry (design coordinates).
const double _frontCenterX = 450;
const double _frontCenterY = 522;
const double _frontHalfW = 306;
const double _frontHalfH = 212;
const double _frontRadius = 84;

const double _backCenterX = 446;
const double _backCenterY = 470;
const double _backHalfW = 298;
const double _backHalfH = 206;
const double _backRadius = 72;
const double _backAngle = 6.5 * math.pi / 180;

// Clasp geometry.
const double _claspCenterX = 738;
const double _claspCenterY = 522;
const double _claspHalfW = 102;
const double _claspHalfH = 56;
const double _claspRadius = 56;
const double _studX = 702;
const double _studY = 522;
const double _studRadius = 22;

// Coin geometry.
const double _coinX = 786;
const double _coinY = 706;
const double _coinRadius = 116;

const Rgb _white = Rgb(255, 255, 255);

/// A plain sRGB colour with 0-255 components.
class Rgb {
  const Rgb(this.r, this.g, this.b);

  Rgb.hex(int value)
    : r = ((value >> 16) & 0xFF).toDouble(),
      g = ((value >> 8) & 0xFF).toDouble(),
      b = (value & 0xFF).toDouble();

  final double r;
  final double g;
  final double b;
}

Rgb _mix(Rgb a, Rgb b, double t) {
  final double k = _clamp01(t);
  return Rgb(
    a.r + (b.r - a.r) * k,
    a.g + (b.g - a.g) * k,
    a.b + (b.b - a.b) * k,
  );
}

Rgb _multiStop(Rgb a, Rgb b, Rgb c, double t, double midPoint) {
  if (t <= midPoint) {
    return _mix(a, b, t / midPoint);
  }
  return _mix(b, c, (t - midPoint) / (1 - midPoint));
}

double _clamp01(double value) => value.clamp(0.0, 1.0).toDouble();

double _smoothstep(double edge0, double edge1, double value) {
  final double t = _clamp01((value - edge0) / (edge1 - edge0));
  return t * t * (3 - 2 * t);
}

/// A premultiplied floating-point RGBA canvas.
class _Canvas {
  _Canvas() : _data = Float64List(_size * _size * 4);

  final Float64List _data;

  /// Writes an opaque pixel.
  void setOpaque(int x, int y, Rgb color) {
    final int i = (y * _size + x) * 4;
    _data[i] = color.r / 255;
    _data[i + 1] = color.g / 255;
    _data[i + 2] = color.b / 255;
    _data[i + 3] = 1;
  }

  /// Composites [color] with coverage [alpha] over the existing pixel.
  void blend(int x, int y, Rgb color, double alpha) {
    if (alpha <= 0) {
      return;
    }
    final double a = alpha >= 1 ? 1.0 : alpha;
    final int i = (y * _size + x) * 4;
    final double inv = 1 - a;
    _data[i] = (color.r / 255) * a + _data[i] * inv;
    _data[i + 1] = (color.g / 255) * a + _data[i + 1] * inv;
    _data[i + 2] = (color.b / 255) * a + _data[i + 2] * inv;
    _data[i + 3] = a + _data[i + 3] * inv;
  }

  /// Encodes the canvas into a PNG byte list with straight alpha.
  Uint8List encodePng() {
    final Uint8List pixels = Uint8List(_size * _size * 4);
    for (int p = 0; p < _size * _size; p++) {
      final int i = p * 4;
      final double a = _data[i + 3];
      if (a <= 0.0001) {
        continue;
      }
      // Keep fully opaque images free of unnecessary alpha noise.
      pixels[i] = _toByte(_data[i] / a);
      pixels[i + 1] = _toByte(_data[i + 1] / a);
      pixels[i + 2] = _toByte(_data[i + 2] / a);
      pixels[i + 3] = _toByte(a);
    }
    final img.Image image = img.Image.fromBytes(
      width: _size,
      height: _size,
      bytes: pixels.buffer,
      bytesOffset: pixels.offsetInBytes,
      numChannels: 4,
      order: img.ChannelOrder.rgba,
    );
    return img.encodePng(image);
  }

  static int _toByte(double value) => (value * 255).round().clamp(0, 255);
}

// ---------------------------------------------------------------------------
// Signed distance primitives (negative values are inside the shape)
// ---------------------------------------------------------------------------

double _sdCircle(double px, double py, double cx, double cy, double radius) {
  final double dx = px - cx;
  final double dy = py - cy;
  return math.sqrt(dx * dx + dy * dy) - radius;
}

double _sdRoundBox(
  double px,
  double py,
  double cx,
  double cy,
  double halfW,
  double halfH,
  double radius,
) {
  final double qx = (px - cx).abs() - halfW + radius;
  final double qy = (py - cy).abs() - halfH + radius;
  final double ax = math.max(qx, 0.0);
  final double ay = math.max(qy, 0.0);
  return math.sqrt(ax * ax + ay * ay) +
      math.min(math.max(qx, qy), 0.0) -
      radius;
}

double _sdRotatedRoundBox(
  double px,
  double py,
  double cx,
  double cy,
  double halfW,
  double halfH,
  double radius,
  double angle,
) {
  final double dx = px - cx;
  final double dy = py - cy;
  final double cosA = math.cos(angle);
  final double sinA = math.sin(angle);
  final double lx = dx * cosA + dy * sinA;
  final double ly = -dx * sinA + dy * cosA;
  return _sdRoundBox(lx, ly, 0, 0, halfW, halfH, radius);
}

double _sdSegment(
  double px,
  double py,
  double ax,
  double ay,
  double bx,
  double by,
  double halfWidth,
) {
  final double pax = px - ax;
  final double pay = py - ay;
  final double bax = bx - ax;
  final double bay = by - ay;
  final double denom = bax * bax + bay * bay;
  final double h = denom == 0 ? 0.0 : _clamp01((pax * bax + pay * bay) / denom);
  final double dx = pax - bax * h;
  final double dy = pay - bay * h;
  return math.sqrt(dx * dx + dy * dy) - halfWidth;
}

double _mod(double value, double period) {
  final double result = value % period;
  return result < 0 ? result + period : result;
}

/// Distance to a circular arc stroke with round end caps.
///
/// [sweep] is measured in radians; positive values sweep clockwise on screen
/// (increasing angle), negative values sweep counter-clockwise.
double _sdArcStroke(
  double px,
  double py,
  double cx,
  double cy,
  double radius,
  double startAngle,
  double sweep,
  double halfWidth,
) {
  final double dx = px - cx;
  final double dy = py - cy;
  final double len = math.sqrt(dx * dx + dy * dy);
  final double angle = math.atan2(dy, dx);
  final double delta = sweep >= 0
      ? _mod(angle - startAngle, math.pi * 2)
      : _mod(startAngle - angle, math.pi * 2);
  if (delta <= sweep.abs()) {
    return (len - radius).abs() - halfWidth;
  }
  final double sx = cx + radius * math.cos(startAngle);
  final double sy = cy + radius * math.sin(startAngle);
  final double endAngle = startAngle + sweep;
  final double ex = cx + radius * math.cos(endAngle);
  final double ey = cy + radius * math.sin(endAngle);
  final double dStart = math.sqrt(
    (px - sx) * (px - sx) + (py - sy) * (py - sy),
  );
  final double dEnd = math.sqrt((px - ex) * (px - ex) + (py - ey) * (py - ey));
  return math.min(dStart, dEnd) - halfWidth;
}

/// Signed distance to the embossed "Rs" mark on the coin.
double _sdRupeeMark(double px, double py) {
  const double stroke = 7.4;
  const double top = _coinY - 48;
  const double mid = _coinY - 5;
  const double bottom = _coinY + 50;
  const double stemX = _coinX - 52;
  const double bowlX = _coinX - 29.5;
  final double bowlRadius = (mid - top) / 2;
  final double bowlCenterY = (top + mid) / 2;

  double d = _sdSegment(px, py, stemX, top, stemX, bottom, stroke);
  d = math.min(d, _sdSegment(px, py, stemX, top, bowlX, top, stroke));
  d = math.min(
    d,
    _sdArcStroke(
      px,
      py,
      bowlX,
      bowlCenterY,
      bowlRadius,
      -math.pi / 2,
      math.pi,
      stroke,
    ),
  );
  d = math.min(d, _sdSegment(px, py, bowlX, mid, stemX, mid, stroke));
  d = math.min(d, _sdSegment(px, py, bowlX, mid, _coinX - 2, bottom, stroke));

  // Lowercase "s" made from two touching circular arcs.
  const double sHalfStroke = 7.4;
  const double sRadius = 17.5;
  final double sCenterX = _coinX + 27;
  final double sTopCenterY = _coinY - 18;
  final double sBottomCenterY = _coinY + 18;
  d = math.min(
    d,
    _sdArcStroke(
      px,
      py,
      sCenterX,
      sTopCenterY,
      sRadius,
      -35 * math.pi / 180,
      -235 * math.pi / 180,
      sHalfStroke,
    ),
  );
  d = math.min(
    d,
    _sdArcStroke(
      px,
      py,
      sCenterX,
      sBottomCenterY,
      sRadius,
      -90 * math.pi / 180,
      235 * math.pi / 180,
      sHalfStroke,
    ),
  );
  return d;
}

// ---------------------------------------------------------------------------
// Artwork
// ---------------------------------------------------------------------------

void _paintBackground(_Canvas canvas) {
  final Rgb start = Rgb.hex(_tealBright);
  final Rgb middle = Rgb.hex(_teal);
  final Rgb end = Rgb.hex(_indigo);
  final Rgb topGlow = Rgb.hex(_aquaGlow);
  final Rgb bottomGlow = Rgb.hex(_blueGlow);
  const Rgb deepNavy = Rgb(8, 20, 68);

  for (int y = 0; y < _size; y++) {
    final double v = (y + 0.5) / _size;
    for (int x = 0; x < _size; x++) {
      final double u = (x + 0.5) / _size;
      final double t = _clamp01(((u + v) * 0.5 - 0.03) / 0.94);
      Rgb color = _multiStop(start, middle, end, t, 0.44);

      // Soft studio highlight in the upper-left corner.
      final double hl = _dist(u, v, 0.16, 0.08) / 0.62;
      if (hl < 1) {
        color = _mix(color, _white, 0.11 * math.pow(1 - hl, 2).toDouble());
      }

      // Cool glow behind the wallet.
      final double glowTop = _dist(u, v, 0.8, 0.16) / 0.46;
      if (glowTop < 1) {
        color = _mix(
          color,
          topGlow,
          0.16 * math.pow(1 - glowTop, 1.7).toDouble(),
        );
      }

      // Indigo glow in the lower-left corner.
      final double glowBottom = _dist(u, v, 0.06, 0.96) / 0.5;
      if (glowBottom < 1) {
        color = _mix(
          color,
          bottomGlow,
          0.14 * math.pow(1 - glowBottom, 2).toDouble(),
        );
      }

      // Gentle vignette toward the bottom-right edge.
      final double vignette =
          _smoothstep(0.68, 1.08, u) * _smoothstep(0.62, 1.08, v);
      if (vignette > 0) {
        color = _mix(color, deepNavy, 0.16 * vignette);
      }

      canvas.setOpaque(x, y, color);
    }
  }
}

double _dist(double x1, double y1, double x2, double y2) {
  final double dx = x1 - x2;
  final double dy = y1 - y2;
  return math.sqrt(dx * dx + dy * dy);
}

/// Draws the white wallet and gold coin logo.
///
/// [scale] lets the same vector artwork be rendered smaller for Android's
/// adaptive-icon foreground. [mapX]/[mapY] translate an output pixel into
/// design coordinates.
void _paintLogo(
  _Canvas canvas, {
  required double scale,
  double centerX = _size / 2,
  double centerY = _size / 2,
}) {
  // Bounding box of all logo layers in design space, padded for shadows.
  const double minX = 70;
  const double maxX = 990;
  const double minY = 170;
  const double maxY = 920;

  // Coverage of a shape from its signed distance in design units.
  double cov(double d) => _clamp01(0.5 - d * scale);

  // Soft shadow alpha for a signed distance.
  double shadow(double d, double blur, double strength) {
    final double dpx = d * scale;
    final double bpx = blur * scale;
    return strength * (1 - _smoothstep(-bpx, bpx, dpx));
  }

  for (int y = 0; y < _size; y++) {
    for (int x = 0; x < _size; x++) {
      // Map the output pixel into design space. For the main icon
      // (scale 1, centred on the canvas) this is simply x + 0.5, y + 0.5.
      final double px = centerX + (x + 0.5 - _size / 2) / scale;
      final double py = centerY + (y + 0.5 - _size / 2) / scale;
      if (px < minX || px > maxX || py < minY || py > maxY) {
        continue;
      }

      // --- Wallet back panel ------------------------------------------
      final double backD = _sdRotatedRoundBox(
        px,
        py - 20,
        _backCenterX,
        _backCenterY,
        _backHalfW,
        _backHalfH,
        _backRadius,
        _backAngle,
      );
      canvas.blend(x, y, const Rgb(5, 14, 48), shadow(backD, 26, 0.26));

      final double backShape = _sdRotatedRoundBox(
        px,
        py,
        _backCenterX,
        _backCenterY,
        _backHalfW,
        _backHalfH,
        _backRadius,
        _backAngle,
      );
      final double backCov = cov(backShape);
      if (backCov > 0) {
        final double bt = _clamp01(
          ((px - 180) * 0.45 + (py - 250) * 0.55) / 500,
        );
        final Rgb backColor = _mix(
          const Rgb(0xE4, 0xFB, 0xFC),
          const Rgb(0xB8, 0xE8, 0xF0),
          bt,
        );
        canvas.blend(x, y, backColor, backCov);
      }

      // --- Wallet front body ------------------------------------------
      final double frontShadowD = _sdRoundBox(
        px,
        py - 24,
        _frontCenterX,
        _frontCenterY,
        _frontHalfW,
        _frontHalfH,
        _frontRadius,
      );
      canvas.blend(x, y, const Rgb(5, 14, 48), shadow(frontShadowD, 30, 0.3));

      final double frontD = _sdRoundBox(
        px,
        py,
        _frontCenterX,
        _frontCenterY,
        _frontHalfW,
        _frontHalfH,
        _frontRadius,
      );
      final double frontCov = cov(frontD);
      if (frontCov > 0) {
        final double ft = _clamp01(
          (py - (_frontCenterY - _frontHalfH)) / (_frontHalfH * 2),
        );
        final Rgb bodyColor = _mix(
          _white,
          const Rgb(0xEC, 0xF6, 0xF8),
          ft * 0.9,
        );
        canvas.blend(x, y, bodyColor, frontCov);
      }

      // --- Clasp strap -------------------------------------------------
      final double claspD = _sdRoundBox(
        px,
        py,
        _claspCenterX,
        _claspCenterY,
        _claspHalfW,
        _claspHalfH,
        _claspRadius,
      );
      if (claspD < 40) {
        final double claspShadowD = _sdRoundBox(
          px,
          py - 12,
          _claspCenterX,
          _claspCenterY,
          _claspHalfW,
          _claspHalfH,
          _claspRadius,
        );
        // Keep the drop shadow from spilling over the white body above the
        // clasp.
        final double spill = 1 - cov(frontD - 6);
        canvas.blend(
          x,
          y,
          const Rgb(8, 22, 62),
          shadow(claspShadowD, 18, 0.3) * spill,
        );
      }
      final double claspCov = cov(claspD);
      if (claspCov > 0) {
        final double ct = _clamp01(
          (px - (_claspCenterX - _claspHalfW)) / (_claspHalfW * 2),
        );
        final Rgb strapColor = _multiStop(
          const Rgb(0x00, 0xA8, 0xB8),
          const Rgb(0x0E, 0x77, 0x95),
          Rgb.hex(_indigo),
          ct,
          0.5,
        );
        canvas.blend(x, y, strapColor, claspCov);
      }

      // Gold snap button on the strap.
      final double studShadowD = _sdCircle(
        px,
        py - 4,
        _studX,
        _studY,
        _studRadius,
      );
      canvas.blend(
        x,
        y,
        const Rgb(10, 30, 60),
        shadow(studShadowD, 6, 0.28) * cov(claspD),
      );
      final double studD = _sdCircle(px, py, _studX, _studY, _studRadius);
      final double studCov = cov(studD);
      if (studCov > 0) {
        final double st = _clamp01(
          (_dist(px, py, _studX - 7, _studY - 8) / (_studRadius * 1.9)),
        );
        final Rgb studColor = _mix(
          const Rgb(0xFF, 0xEC, 0x9A),
          const Rgb(0xF4, 0xAC, 0x1E),
          st,
        );
        canvas.blend(x, y, studColor, studCov);
      }

      // --- Gold coin ---------------------------------------------------
      final double coinShadowD = _sdCircle(
        px,
        py - 14,
        _coinX,
        _coinY,
        _coinRadius,
      );
      canvas.blend(x, y, const Rgb(6, 16, 52), shadow(coinShadowD, 26, 0.34));

      final double coinD = _sdCircle(px, py, _coinX, _coinY, _coinRadius);
      final double coinCov = cov(coinD);
      if (coinCov > 0) {
        final double ct = _clamp01(
          (((px - _coinX) + (py - _coinY)) / (_coinRadius * 2)) * 0.5 + 0.5,
        );
        Rgb coinColor = _multiStop(
          const Rgb(0xFF, 0xF1, 0xAE),
          const Rgb(0xFF, 0xD1, 0x4D),
          const Rgb(0xE9, 0x94, 0x0C),
          ct,
          0.52,
        );

        // Warm core highlight.
        final double core = _dist(px, py, _coinX - 38, _coinY - 44) / 88;
        if (core < 1) {
          coinColor = _mix(
            coinColor,
            _white,
            0.32 * math.pow(1 - core, 1.6).toDouble(),
          );
        }

        canvas.blend(x, y, coinColor, coinCov);
      }

      // Embossed inner rim.
      final double rimD = (coinD + 15).abs() - 3.1;
      canvas.blend(x, y, const Rgb(0xC4, 0x76, 0x00), cov(rimD) * 0.42);

      // Specular arc along the upper-left rim.
      final double specD = _sdArcStroke(
        px,
        py,
        _coinX,
        _coinY,
        _coinRadius - 25,
        198 * math.pi / 180,
        58 * math.pi / 180,
        4.6,
      );
      canvas.blend(x, y, _white, cov(specD) * 0.62 * coinCov);

      // Small sparkle on the lower-right rim.
      final double glintD = _sdArcStroke(
        px,
        py,
        _coinX,
        _coinY,
        _coinRadius - 25,
        32 * math.pi / 180,
        34 * math.pi / 180,
        3.4,
      );
      canvas.blend(x, y, _white, cov(glintD) * 0.34 * coinCov);

      // Embossed "Rs" mark with a soft shadow and crisp face.
      final double markShadowD = _sdRupeeMark(px, py - 4);
      final double markShadow =
          0.34 *
          (1 - _smoothstep(-2.4 * scale, 2.4 * scale, markShadowD * scale));
      canvas.blend(x, y, const Rgb(0x8C, 0x53, 0x00), markShadow * coinCov);
      final double markD = _sdRupeeMark(px, py);
      canvas.blend(x, y, const Rgb(0xFF, 0xFD, 0xF6), cov(markD) * 0.99);
    }
  }
}

String _writePng(String relativePath, _Canvas canvas) {
  final File file = File(relativePath);
  file.parent.createSync(recursive: true);
  final Uint8List bytes = canvas.encodePng();
  file.writeAsBytesSync(bytes, flush: true);
  return '${file.path} (${bytes.length} bytes)';
}

void main() {
  final _Canvas background = _Canvas();
  _paintBackground(background);

  final _Canvas main = _Canvas();
  _paintBackground(main);
  _paintLogo(main, scale: 1);

  // Android adaptive icon layers: full-bleed gradient plus the logo centred
  // inside the circular safe zone using a transparent background.
  final _Canvas foreground = _Canvas();
  _paintLogo(
    foreground,
    scale: 0.72,
    centerX: _logoCenterX,
    centerY: _logoCenterY,
  );

  // Web / maskable icon: padded so the whole logo survives circular masks.
  final _Canvas web = _Canvas();
  _paintBackground(web);
  _paintLogo(web, scale: 0.78, centerX: _logoCenterX, centerY: _logoCenterY);

  stdout.writeln(_writePng('assets/icon/app_icon.png', main));
  stdout.writeln(_writePng('assets/icon/app_icon_background.png', background));
  stdout.writeln(_writePng('assets/icon/app_icon_foreground.png', foreground));
  stdout.writeln(_writePng('assets/icon/app_icon_web.png', web));
  stdout.writeln('Generated ${_size}x$_size launcher icon artwork.');
}
