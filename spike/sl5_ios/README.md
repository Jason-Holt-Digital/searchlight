# sl5_ios (throwaway)

iPhone benchmark for the SL-5 spike. `python3 ../sl5/phone_assets.py assets/bench MODEL ...`
fills `assets/bench/` (not in git), then `flutter build ios --release`. The app
writes `tmp/sl5_results.json` in its container. See `../sl5/README.md`.
