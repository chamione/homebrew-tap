require "digest"
require "json"
require "net/http"
require "openssl"
require "securerandom"
require "tempfile"
require "time"
require "uri"

API = "https://www.virustotal.com/api/v3".freeze
CURL = %w[curl --disable --fail --silent --show-error --location --proto =https
          --proto-redir =https --connect-timeout 15 --retry 2].freeze
DIRECT_UPLOAD_LIMIT = 32 * 1024 * 1024
POLL_INTERVAL = 20
POLL_TIMEOUT = 20 * 60
SHA256_PATTERN = "[a-f0-9]{64}".freeze

Target = Struct.new(:package, :arch, :url, :sha256) do
  def label
    arch ? "#{package} (#{arch})" : package
  end
end

def single_capture(text, pattern, label)
  captures = text.scan(pattern).uniq
  abort "Expected exactly one #{label}" unless captures.length == 1
  captures.first.first
end

def interpolate(template, variables, path)
  result = template.gsub(/#\{(\w+)\}/) do
    name = Regexp.last_match(1)
    variables.fetch(name) { abort "Unknown placeholder \#{#{name}} in #{path}" }
  end
  abort "Unresolved placeholder in #{path}: #{result}" if result.include?("\#{")
  result
end

def sha256_digests(text, path)
  lines = text.lines
  start = lines.index { |line| line.start_with?("  sha256 ") }
  abort "Could not find a sha256 stanza in #{path}" unless start

  block = [lines[start]]
  lines[(start + 1)..].each do |line|
    break unless line.match?(/\A {3,}\w+:/)

    block << line
  end

  joined = block.join
  digests = joined.scan(/(\w+):\s*"(#{SHA256_PATTERN})"/).to_h
  return digests unless digests.empty?

  single = joined[/"(#{SHA256_PATTERN})"/, 1]
  abort "Could not parse the sha256 stanza in #{path}" unless single

  { nil => single }
end

def cask_targets(path)
  text = File.read(path)
  name = single_capture(text, /^cask "([^"]+)" do$/, "cask stanza in #{path}")
  version = single_capture(text, /^  version "([^"]+)"$/, "version stanza in #{path}")
  arch_line = text[/^  arch (.+)$/, 1]
  arches = arch_line ? arch_line.scan(/(\w+):\s*"([^"]+)"/).to_h : {}
  url = single_capture(text, /^  url "([^"]+)"/, "url stanza in #{path}")
  digests = sha256_digests(text, path)

  return [Target.new(name, nil, interpolate(url, { "version" => version }, path), digests[nil])] if digests.key?(nil)

  digests.map do |arch, sha256|
    arch_value = arches.fetch(arch) { abort "No arch mapping for #{arch} in #{path}" }
    Target.new(name, arch, interpolate(url, { "version" => version, "arch" => arch_value }, path), sha256)
  end
end

def formula_targets(path)
  text = File.read(path)
  name = single_capture(text, /^class (\w+) < Formula$/, "formula class in #{path}")
  abort "Multiple formula classes in #{path}" unless text.scan(/^class \w+ < Formula$/).length == 1
  version = text[/^  version "([^"]+)"$/, 1]
  url = single_capture(text, /^  url "([^"]+)"/, "url stanza in #{path}")
  sha256 = single_capture(text, /^  sha256 "(#{SHA256_PATTERN})"/, "sha256 stanza in #{path}")
  variables = version ? { "version" => version } : {}
  [Target.new(name, nil, interpolate(url, variables, path), sha256)]
end

def parse_targets(paths)
  paths.flat_map do |path|
    abort "No such package file: #{path}" unless File.file?(path)

    text = File.read(path)
    if text.match?(/^cask "/)
      cask_targets(path)
    elsif text.match?(/^class \w+ < Formula$/)
      formula_targets(path)
    else
      abort "Unrecognized package definition: #{path}"
    end
  end
end

class VirusTotal
  TRANSIENT_STATUS = [429, 500, 502, 503, 504].freeze
  MAX_RETRIES = 4

  def initialize(api_key)
    @api_key = api_key
  end

  def file_report(sha256)
    status, body = request(:get, "/files/#{sha256}")
    return nil if status == 404

    expect_success(status, body, "file report for #{sha256}")
    body.dig("data", "attributes") or abort "VirusTotal returned no attributes for #{sha256}"
  end

  def submit(path)
    upload_url = if File.size(path) > DIRECT_UPLOAD_LIMIT
      status, body = request(:get, "/files/upload_url")
      expect_success(status, body, "upload URL for files larger than 32 MB")
      body.fetch("data")
    else
      "#{API}/files"
    end

    status, body = request(:post, upload_url, multipart: path)
    expect_success(status, body, "upload of #{File.basename(path)}")
    body.dig("data", "id") or abort "VirusTotal returned no analysis id for #{File.basename(path)}"
  end

  def analysis(id)
    status, body = request(:get, "/analyses/#{id}")
    expect_success(status, body, "analysis #{id}")
    body.dig("data", "attributes") or abort "VirusTotal returned no attributes for analysis #{id}"
  end

  def wait_for_analysis(id)
    deadline = Time.now + POLL_TIMEOUT
    loop do
      attributes = analysis(id)
      return attributes if attributes["status"] == "completed"
      abort "VirusTotal analysis #{id} did not complete within #{POLL_TIMEOUT / 60} minutes" if Time.now >= deadline

      sleep POLL_INTERVAL
    end
  end

  private

  def request(method, target, multipart: nil, attempt: 0)
    url = target.start_with?("https://") ? target : "#{API}#{target}"
    uri = URI(url)
    abort "Refusing non-HTTPS VirusTotal URL: #{url}" unless uri.is_a?(URI::HTTPS)
    req = method == :get ? Net::HTTP::Get.new(uri) : Net::HTTP::Post.new(uri)
    # VirusTotal documents the one-time upload URL as taking the same request format as POST /files.
    req["x-apikey"] = @api_key
    req["Accept"] = "application/json"
    if multipart
      boundary = "----virustotal-#{SecureRandom.hex(16)}"
      req["Content-Type"] = "multipart/form-data; boundary=#{boundary}"
      req.body = multipart_body(multipart, boundary)
    end

    response = begin
      Net::HTTP.start(uri.host, uri.port, use_ssl: true,
                      open_timeout: 30, read_timeout: 180, write_timeout: 180) do |http|
        http.request(req)
      end
    rescue IOError, SystemCallError, SocketError, Timeout::Error, OpenSSL::SSL::SSLError, Net::HTTPBadResponse => e
      raise if attempt >= MAX_RETRIES

      wait = retry_delay(nil, attempt)
      warn "VirusTotal request failed (#{e.class}: #{e.message}); retrying in #{wait}s"
      sleep wait
      return request(method, target, multipart: multipart, attempt: attempt + 1)
    end
    status = response.code.to_i
    if TRANSIENT_STATUS.include?(status) && attempt < MAX_RETRIES
      wait = retry_delay(response, attempt)
      warn "VirusTotal returned HTTP #{status}; retrying in #{wait}s"
      sleep wait
      return request(method, target, multipart: multipart, attempt: attempt + 1)
    end

    body = begin
      JSON.parse(response.body.to_s)
    rescue JSON::ParserError
      nil
    end
    [status, body]
  end

  def retry_delay(response, attempt)
    retry_after = response ? response["Retry-After"].to_s : ""
    wait = retry_after.match?(/\A\d+\z/) ? retry_after.to_i : (attempt + 1) * 15
    wait.clamp(1, 120)
  end

  def multipart_body(path, boundary)
    header = "--#{boundary}\r\n" \
             "Content-Disposition: form-data; name=\"file\"; filename=\"#{File.basename(path)}\"\r\n" \
             "Content-Type: application/octet-stream\r\n\r\n"
    File.open(path, "rb") do |file|
      header.b << file.read << "\r\n--#{boundary}--\r\n"
    end
  end

  def expect_success(status, body, label)
    return if (200..299).cover?(status)

    detail = body.is_a?(Hash) ? body.dig("error", "message") : nil
    abort "VirusTotal request failed for #{label}: HTTP #{status}#{detail ? " (#{detail})" : ""}"
  end
end

def report_url(sha256)
  "https://www.virustotal.com/gui/file/#{sha256}"
end

def scan_new_file(vt, target)
  Tempfile.create(["virustotal-", File.extname(URI(target.url).path)], binmode: true) do |file|
    puts "  Not in VirusTotal yet; downloading #{target.url}"
    abort "Download failed for #{target.url}" unless system(*CURL, "--max-time", "900", "--output", file.path, target.url)
    abort "SHA-256 mismatch for #{target.url}" unless Digest::SHA256.file(file.path).hexdigest == target.sha256

    puts "  Uploading #{File.size(file.path)} bytes for analysis"
    id = vt.submit(file.path)
    puts "  Waiting for analysis #{id}"
    vt.wait_for_analysis(id)
  end
end

def scan(vt, target)
  puts "Checking #{target.label}: #{target.sha256}"
  attributes = vt.file_report(target.sha256)
  if attributes
    source = "existing report"
    stats = attributes["last_analysis_stats"]
    results = attributes["last_analysis_results"]
  else
    source = "new submission"
    attributes = scan_new_file(vt, target)
    stats = attributes["stats"]
    results = attributes["results"]
  end
  abort "VirusTotal returned no statistics for #{target.label}" unless stats.is_a?(Hash)

  stats = stats.transform_keys(&:to_s)
  results = {} unless results.is_a?(Hash)
  detections = results.select { |_engine, result| %w[malicious suspicious].include?(result["category"]) }
                      .map { |engine, result| [result["engine_name"] || engine, result] }
                      .sort_by { |engine, result| [result["category"] == "malicious" ? 0 : 1, engine.to_s.downcase] }
  { target: target, source: source, stats: stats, detections: detections }
end

def print_row(row)
  stats = row[:stats]
  engines = stats.values.sum
  puts "#{row[:target].label}: #{stats.fetch("malicious", 0)} malicious, #{stats.fetch("suspicious", 0)} suspicious, " \
       "#{stats.fetch("undetected", 0)} undetected, #{stats.fetch("harmless", 0)} harmless " \
       "of #{engines} engines (#{row[:source]}) #{report_url(row[:target].sha256)}"
  row[:detections].each do |engine, result|
    puts "  #{result["category"]}: #{engine}: #{result["result"]}"
  end
end

def write_summary(rows)
  lines = [
    "## VirusTotal scan",
    "",
    "| Package | Source | Malicious | Suspicious | Undetected | Harmless | Other | SHA-256 |",
    "| --- | --- | ---: | ---: | ---: | ---: | ---: | --- |",
  ]
  rows.each do |row|
    stats = row[:stats]
    counted = %w[malicious suspicious undetected harmless].sum { |key| stats.fetch(key, 0) }
    sha256 = row[:target].sha256
    lines << "| #{row[:target].label} | #{row[:source]} | #{stats.fetch("malicious", 0)} | " \
             "#{stats.fetch("suspicious", 0)} | #{stats.fetch("undetected", 0)} | #{stats.fetch("harmless", 0)} | " \
             "#{stats.values.sum - counted} | [`#{sha256}`](#{report_url(sha256)}) |"
  end

  detections = rows.flat_map do |row|
    row[:detections].map { |engine, result| "- #{row[:target].label}: #{result["category"]} — #{engine}: #{result["result"]}" }
  end
  lines += ["", "### Detections", ""] + detections unless detections.empty?

  File.open(ENV.fetch("GITHUB_STEP_SUMMARY"), "a") { |file| file.puts(lines.join("\n")) }
end

def main(argv)
  usage = "Usage: VIRUSTOTAL_API_KEY=... ruby scripts/check-virustotal.rb PACKAGE.rb [...]"
  api_key = ENV["VIRUSTOTAL_API_KEY"].to_s
  abort "VIRUSTOTAL_API_KEY is not set.\n#{usage}" if api_key.empty?
  abort usage if argv.empty?

  raw_max = ENV["VIRUSTOTAL_MAX_MALICIOUS"].to_s
  max_malicious = begin
    Integer(raw_max.empty? ? "0" : raw_max, 10)
  rescue ArgumentError
    abort "VIRUSTOTAL_MAX_MALICIOUS must be a non-negative integer"
  end
  abort "VIRUSTOTAL_MAX_MALICIOUS must be a non-negative integer" if max_malicious.negative?

  targets = parse_targets(argv)
  vt = VirusTotal.new(api_key)
  rows = targets.map { |target| scan(vt, target) }

  rows.each { |row| print_row(row) }
  write_summary(rows) unless ENV["GITHUB_STEP_SUMMARY"].to_s.empty?

  # VirusTotal's `malicious` counter decides pass/fail; `suspicious` only warns.

  actions = ENV["GITHUB_ACTIONS"] == "true"
  rows.each do |row|
    label = row[:target].label
    malicious = row[:stats].fetch("malicious", 0)
    suspicious = row[:stats].fetch("suspicious", 0)
    if malicious > max_malicious && actions
      puts "::error title=VirusTotal::#{label} has #{malicious} malicious detection(s)"
    elsif suspicious.positive? && actions
      puts "::warning title=VirusTotal::#{label} has #{suspicious} suspicious detection(s)"
    end
  end

  failed = rows.select { |row| row[:stats].fetch("malicious", 0) > max_malicious }
  abort "VirusTotal found malicious detections above the threshold (#{max_malicious})" unless failed.empty?

  puts "VirusTotal checks passed."
end

main(ARGV) if $PROGRAM_NAME == __FILE__
