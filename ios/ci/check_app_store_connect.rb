# Checks the App Store Connect secrets before a Mac is used. The log is public, so it only prints yes/no results.
require "openssl"
require "json"
require "net/http"
require "base64"

BUNDLE_ID = ENV.fetch("BUNDLE_ID")
problems = []
fail_with = lambda do |list|
  list.each { |p| puts "::error::#{p}" }
  exit 1
end

key_id, issuer, team, p8 = %w[KEY_ID ISSUER_ID TEAM_ID KEY_P8].map { |n| ENV[n].to_s.strip }
problems << "ASC_KEY_ID should be 10 letters and digits" unless key_id.match?(/\A[A-Z0-9]{10}\z/)
problems << "ASC_ISSUER_ID should be a UUID such as 12345678-1234-1234-1234-123456789012" unless issuer.match?(/\A\h{8}(-\h{4}){3}-\h{12}\z/)
problems << "APPLE_TEAM_ID should be 10 letters and digits" unless team.match?(/\A[A-Z0-9]{10}\z/)
begin
  key = OpenSSL::PKey.read(p8)
rescue StandardError
  problems << "ASC_KEY_P8 is not a readable key. Paste the whole .p8 file including the BEGIN and END lines"
end
fail_with.(problems) unless problems.empty?

b64 = ->(s) { Base64.urlsafe_encode64(s, padding: false) }
now = Time.now.to_i
input = [{ alg: "ES256", kid: key_id, typ: "JWT" }, { iss: issuer, iat: now, exp: now + 600, aud: "appstoreconnect-v1" }]
        .map { |h| b64.(h.to_json) }.join(".")
r, s = OpenSSL::ASN1.decode(key.sign("SHA256", input)).value.map { |i| i.value.to_s(2).rjust(32, "\0") }
token = "#{input}.#{b64.(r + s)}"

get = lambda do |path, query|
  uri = URI("https://api.appstoreconnect.apple.com/v1/#{path}")
  uri.query = URI.encode_www_form(query)
  response = Net::HTTP.get_response(uri, "Authorization" => "Bearer #{token}")
  [response.code.to_i, (JSON.parse(response.body) rescue {})]
end

status, apps = get.("apps", "filter[bundleId]" => BUNDLE_ID, "fields[apps]" => "bundleId")
puts "API key: HTTP #{status}"
fail_with.(["Apple rejects the API key. Key ID, issuer ID and .p8 file must belong to the same team key"]) if status == 401
if status != 200
  code = apps.dig("errors", 0, "code")
  fail_with.(["Apple refuses access to the app list: HTTP #{status} #{code}. Check the key's role and any pending agreements"])
end

_, ids = get.("bundleIds", "filter[identifier]" => BUNDLE_ID)
id = (ids["data"] || []).find { |d| d.dig("attributes", "identifier") == BUNDLE_ID }
app = apps["data"].any? { |d| d.dig("attributes", "bundleId") == BUNDLE_ID }
signing, = get.("certificates", "limit" => 1)
puts "Bundle ID registered: #{!id.nil?}", "App exists: #{app}", "Key may sign: #{signing == 200}"
problems << "The bundle ID #{BUNDLE_ID} is not registered in this team" unless id
problems << "App Store Connect has no app with the bundle ID #{BUNDLE_ID}" unless app
problems << "APPLE_TEAM_ID does not match the team of the bundle ID" if id && id.dig("attributes", "seedId") != team
problems << "The API key needs the Admin role for signing" unless signing == 200
fail_with.(problems) unless problems.empty?
puts "Everything is ready for the upload."
