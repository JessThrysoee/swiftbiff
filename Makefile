INSTALL_DIR = /Applications

.PHONY: build install

build:
	xcodebuild -quiet -project swiftbiff.xcodeproj -scheme swiftbiff -configuration Release -derivedDataPath build -allowProvisioningUpdates build

install: build
	while pkill -x SwiftBiff; do sleep 0.2; done
	rm -rf "$(INSTALL_DIR)/SwiftBiff.app"
	cp -R build/Build/Products/Release/SwiftBiff.app "$(INSTALL_DIR)/"
	open "$(INSTALL_DIR)/SwiftBiff.app"
