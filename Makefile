APP := build/novo/Fumes.app
VERSION := $(shell plutil -extract CFBundleShortVersionString raw Support/Info.plist)
ZIP := build/novo/fumes-$(VERSION).zip

.PHONY: app test zip notarize

app:
	./scripts/build.sh $(APP)

test: app
	python3 scripts/test.py $(APP)

# Package the existing app so a stapled build is never re-signed.
zip:
	test "$$(plutil -extract CFBundleShortVersionString raw $(APP)/Contents/Info.plist)" = "$(VERSION)"
	codesign --verify --strict --deep $(APP)
	ditto -c -k --sequesterRsrc --keepParent $(APP) $(ZIP)
	shasum -a 256 $(ZIP)

notarize:
	codesign -dvv $(APP) 2>&1 | grep -q '^Authority=Developer ID Application:'
	codesign -dvv $(APP) 2>&1 | grep -q '^Timestamp='
	codesign -dvv $(APP) 2>&1 | grep -q 'flags=.*runtime'
	codesign --verify --strict --deep $(APP)
	ditto -c -k --keepParent $(APP) build/novo/notarize.zip
	xcrun notarytool submit build/novo/notarize.zip --key "$$NOTARY_KEY_PATH" \
		--key-id "$$NOTARY_KEY_ID" --issuer "$$NOTARY_ISSUER_ID" --wait --timeout 20m
	xcrun stapler staple $(APP)
	xcrun stapler validate $(APP)
	spctl -a -vv -t exec $(APP) 2>&1 | grep -q 'source=Notarized Developer ID'
