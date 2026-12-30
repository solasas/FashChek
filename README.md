<p align="center">
  <img src="docs/logo.svg" width="160" alt="FashChek logo: a person wearing a dress on a phone screen">
</p>

# FashChek

See how clothes look on you. Pick a photo of a person and one of a top, bottoms
or a dress, and the app creates an image of the person wearing it.

Built with Flutter for Android and iOS.

## Run it

```
flutter pub get
flutter run
```

To build an Android APK: `flutter build apk --release`

## Good to know

- Images are created by the public Hugging Face Space
  [fashn-ai/fashn-vton-1.5](https://huggingface.co/spaces/fashn-ai/fashn-vton-1.5).
  Your photos are uploaded there, and the app asks before the first upload.
- Free use is limited. You can add your own Hugging Face token in Settings.
- Your history is stored only on your phone.
