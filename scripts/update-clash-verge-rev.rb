require "digest"
require "json"
require "open3"
require "tempfile"

UPSTREAM = "clash-verge-rev/clash-verge-rev".freeze
CASK = File.expand_path("../Casks/clash-verge-rev.rb", __dir__).freeze
VERSION = /(?:0|[1-9][0-9]*)\.(?:0|[1-9][0-9]*)\.(?:0|[1-9][0-9]*)/
CURL = %w[curl --disable --fail --silent --show-error --location --proto =https
          --proto-redir =https --connect-timeout 15 --retry 2].freeze

def replace_stanza(text, pattern, value)
  abort "Expected exactly one #{pattern.inspect} stanza" unless text.scan(pattern).length == 1

  text.sub(pattern) { "#{Regexp.last_match(1)}#{value}#{Regexp.last_match(2)}" }
end

def verified_digest(release, version, arch)
  name = "Clash.Verge_#{version}_#{arch}.dmg"
  url = "https://github.com/#{UPSTREAM}/releases/download/v#{version}/#{name}"
  assets = release.fetch("assets").select { |asset| asset["name"] == name }
  asset = assets.first
  unless assets.one? && asset["browser_download_url"] == url && asset["state"] == "uploaded"
    abort "Expected one uploaded asset at #{url}"
  end

  digest = asset["digest"].to_s[/\Asha256:([a-f0-9]{64})\z/, 1]
  abort "Missing SHA-256 in upstream metadata for #{name}" unless digest

  Tempfile.create(["clash-verge-rev-", ".dmg"], binmode: true) do |file|
    abort "Download failed for #{name}" unless system(*CURL, "--max-time", "900", "--output", file.path, url)
    abort "SHA-256 mismatch for #{name}" unless Digest::SHA256.file(file.path).hexdigest == digest
  end
  digest
end

abort "Usage: ruby scripts/update-clash-verge-rev.rb [--verify]" unless [[], ["--verify"]].include?(ARGV)

verify = ARGV == ["--verify"]
original = File.binread(CASK)
version_stanza = /^(  version ")#{VERSION}(")$/
current = original[/^  version "(#{VERSION})"$/, 1]
abort "Could not read the current cask version" unless current

endpoint = verify ? "tags/v#{current}" : "latest"
api_path = "repos/#{UPSTREAM}/releases/#{endpoint}"
json, status = if ENV["GH_TOKEN"].to_s.empty?
  Open3.capture2(*CURL, "--max-time", "30", "--header", "Accept: application/vnd.github+json",
                 "https://api.github.com/#{api_path}")
else
  Open3.capture2("gh", "api", "--hostname", "github.com", api_path)
end
abort "Could not read upstream release metadata for #{api_path}" unless status.success?

release = JSON.parse(json)
version = release["tag_name"].to_s[/\Av(#{VERSION})\z/, 1]
unless version && release["draft"] == false && release["prerelease"] == false
  abort "Expected a stable upstream release with a vMAJOR.MINOR.PATCH tag"
end

if verify
  abort "Upstream returned the wrong release" unless version == current
elsif (version.split(".").map(&:to_i) <=> current.split(".").map(&:to_i)) <= 0
  puts "No newer stable release (cask #{current}, upstream #{version})."
  exit
end

arm = verified_digest(release, version, "aarch64")
intel = verified_digest(release, version, "x64")
updated = replace_stanza(original, version_stanza, version)
updated = replace_stanza(updated, /^(  sha256 arm:   ")[a-f0-9]{64}(",)$/, arm)
updated = replace_stanza(updated, /^(         intel: ")[a-f0-9]{64}(")$/, intel)

if verify
  abort "Cask SHA-256 values differ from the verified release assets" unless updated == original

  puts "Verified both macOS DMGs for v#{version}."
else
  Tempfile.create([".clash-verge-rev-", ".tmp"], File.dirname(CASK), binmode: true) do |file|
    file.write(updated)
    File.chmod(File.stat(CASK).mode & 0o777, file.path)
    file.close
    File.rename(file.path, CASK)
  end
  puts "Updated Clash Verge Rev from #{current} to #{version}."
end
