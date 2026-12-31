import 'package:flutter_test/flutter_test.dart';
import 'package:natchofin/utils/webvtt.dart';

void main() {
  test('lit les répliques, avec ou sans heures, réglages et identifiants', () {
    final cues = parseWebVtt(
      '﻿WEBVTT\r\n\r\nNOTE un commentaire\r\n\r\n'
      '1\r\n00:01.225 --> 00:06.891 region:subtitle line:90%\r\n<i>Bonjour</i>\r\nChihiro\r\n\r\n'
      '01:00:07.164 --> 01:00:09.098\r\nFin',
    );
    expect(cues, [
      (start: 1.225, end: 6.891, text: '<i>Bonjour</i>\nChihiro'),
      (start: 3607.164, end: 3609.098, text: 'Fin'),
    ]);
  });

  test('un fichier vide ou abîmé ne casse rien', () {
    expect(parseWebVtt(''), isEmpty);
    expect(parseWebVtt('WEBVTT\n\nabc --> def\ntexte\n\n00:05.000 --> 00:04.000\nà l’envers'), isEmpty);
  });
}
