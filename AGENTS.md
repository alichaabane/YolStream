# YolStream development

- Read the developer and architecture guides before changing signing, presentation or scene lifecycles.
- Keep the phone target unsigned by default. Use documented APIs and approved entitlements.
- Keep browser, IPTV, local video and capture off the navigation surface. Treat missing capability as unavailable. GPS stationarity cannot establish gear position.
- Preserve the existing navigation, playback and browser owners. Keep test inputs synthetic.
- Run available Python and Swift checks and identify any Xcode or hardware verification still needed.
- Obtain explicit approval before signing, publishing, or activating any workflow.
