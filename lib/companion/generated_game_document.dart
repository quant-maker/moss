import 'game.dart';
import 'shot_bridge.dart';

/// Generated works have always promised inline resources. Enforce that when
/// opening them too: a regex review cannot catch dynamically constructed URLs.
/// Built-in asset directories use their own loader and do not pass here.
String generatedGameDocument(String body) =>
    '<!doctype html><meta charset="utf-8">'
    '<meta http-equiv="Content-Security-Policy" content="'
    "default-src 'none'; script-src 'unsafe-inline' blob:; "
    "style-src 'unsafe-inline'; img-src data: blob:; "
    "media-src data: blob:; font-src data:; connect-src 'none'; "
    "frame-src 'none'; object-src 'none'; base-uri 'none'; form-action 'none'"
    '">'
    '${Game.defaultStyle}$body$kShotScript';
