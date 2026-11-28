<h1>
  <img src="assets/plezy.png" alt="Logo Natchofin" height="24" style="vertical-align: middle;" />
  Natchofin
</h1>

Application pensée pour la télévision qui réunit, avec un seul compte, la
lecture **Jellyfin** et l'exploration du catalogue **HolyArrs** avec envoi de
demandes de films et de séries.

Natchofin est un fork de [Plezy](https://github.com/edde746/plezy). Il n'est
ni affilié au projet Plezy, ni approuvé par lui.

## Plateformes

Android TV (dont Chromecast avec Google TV), Android, iOS, tvOS, macOS,
Windows, Linux. Une version navigateur (PWA) est prévue.

## État

- Phase 1 : renommage, services Plezy coupés, connexion Plex masquée.
- À venir : connexion unifiée Jellyfin et HolyArrs, Explorateur, demandes,
  passage direct de la fiche au lecteur, CI, PWA.

La conception complète est dans
[`docs/superpowers/specs/2026-11-28-natchofin-design.md`](docs/superpowers/specs/2026-11-28-natchofin-design.md).

## Compiler

```bash
flutter pub get
bash scripts/codegen.sh
flutter build apk --release --split-per-abi
```

Icônes : `python3 -I scripts/natchofin/generate_icons.py` (nécessite
`rsvg-convert` et Pillow).

## Licences

- Code : [GPL-3.0](LICENSE), comme Plezy.
- Icône : dérivée du [logo Jellyfin](https://github.com/jellyfin/jellyfin-ux),
  sous licence [CC BY-SA 4.0](https://creativecommons.org/licenses/by-sa/4.0/).
  Les fichiers sources sont dans `assets/natchofin/` et restent sous cette
  même licence.
- Les noms et logos Plezy, Jellyfin et HolyArrs appartiennent à leurs
  propriétaires respectifs.
