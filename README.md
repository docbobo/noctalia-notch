# noctalia-notch

Noctalia plugin for notch-aware bars: a center spacer sized to the display cutout, plus a hover-triggered dynamic island panel.

## Install

```sh
noctalia msg plugins source add noctalia-notch git https://github.com/docbobo/noctalia-notch
noctalia msg plugins enable docbobo/notch-spacer
```

Add the `notch` bar widget (type `docbobo/notch-spacer:notch`) to the center lane of the bar and enable `anchor` on it. The island opens when the pointer enters the notch area and can be switched between `attached` and `floating` in the plugin settings.
