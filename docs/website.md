# GitHub Pages

Edit the static English pages in website/. Keep PRIVACY.md and website/privacy/index.html in sync, including the effective date. Use paths relative to each page for the /Kestrel/ project site.

The altstore workflow on main generates both JSON feeds, copies website/, the existing icons, screenshots and licensed Inter fonts, then publishes site/. Run it manually after merging a website change with `gh workflow run altstore.yml --ref main`. App releases also dispatch it.

For a local preview, run the workflow's mkdir and cp commands from the repository root in a fresh checkout, then run `python3 -m http.server --directory site`. The two JSON files require the generator steps or copies of the live feeds. Test keyboard focus, the copy action, mobile widths and all download links. Verify HTTPS 200 on /Kestrel/, privacy/, support/, altstore.json and altstore-beta.json and parse both JSON files after each deployment.

## App Store handoff for the publisher

- Enter https://ostapyrih.github.io/Kestrel/privacy/ and https://ostapyrih.github.io/Kestrel/support/ in App Store Connect. Provide a readily accessible privacy link inside the app in a separate app change.
- Check App Privacy answers against the signed build, publisher changes, SDKs, relay handling, location sharing and retention. Do not assume “Data Not Collected”. Check Keychain persistence on a device.
- Review iOS location background mode for RNode connectivity against App Review Guideline 2.5.4 before submission.
- Add an App Store badge only after verifying the public product URL.
