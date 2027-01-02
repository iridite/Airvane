cask "airvane" do
  arch arm: "apple-silicon", intel: "intel"

  has_core = File.exist?(File.expand_path("~/Library/Application Support/airvane/core/mihomo"))
  core_suffix = has_core ? "-no-core" : ""

  version "0.5.0"

  on_arm do
    sha256 has_core ? "REPLACE_ARM_NO_CORE_SHA256" \
                    : "REPLACE_ARM_WITH_CORE_SHA256"
  end
  on_intel do
    sha256 has_core ? "REPLACE_INTEL_NO_CORE_SHA256" \
                    : "REPLACE_INTEL_WITH_CORE_SHA256"
  end

  url "https://github.com/iridite/Airvane/releases/download/v#{version}/Airvane-#{version}-#{arch}#{core_suffix}.dmg"
  name "Airvane"
  desc "Native macOS menu bar Mihomo / Concord proxy client with Liquid Glass"
  homepage "https://github.com/iridite/Airvane"

  livecheck do
    url :url
    strategy :github_latest
  end

  depends_on macos: ">= :ventura"

  app "Airvane.app"

  postflight do
    system_command "/usr/bin/xattr", args: ["-dr", "com.apple.quarantine", "#{appdir}/Airvane.app"], must_succeed: false
  end

  uninstall_postflight do
    system_command "/bin/launchctl", args: ["bootout", "system/com.airvane.helper"],
                   sudo: true, must_succeed: false
    system_command "/bin/rm",
                   args: ["-rf", "/Library/LaunchDaemons/com.airvane.helper.plist",
                          "/Library/PrivilegedHelperTools/com.airvane.helper",
                          "/Library/PrivilegedHelperTools/com.airvane.helper.version",
                          "/Library/Application Support/Airvane/core"],
                   sudo: true, must_succeed: false
  end

  uninstall launchctl: "com.airvane.helper",
            quit:      "com.airvane"

  zap trash: [
    "~/Library/Application Support/airvane",
    "~/Library/Caches/com.airvane",
    "~/Library/Preferences/com.airvane.plist",
  ]
end
