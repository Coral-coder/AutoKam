# App Group and iCloud container setup for the TestFlight workflow (installed by Dev_deploy_setup).
#
# Apple's App Store Connect API can switch the App Groups and iCloud capabilities on for a bundle
# ID, but it has no endpoint to create an App Group or iCloud container or to tick one on an App
# ID. The Apple Developer website does that, so this script does it the way fastlane's
# `produce group` / `associate_group` do: through fastlane's spaceship with an Apple ID session.
#
# It reads the plan asc.py ensure-identifiers wrote (IDENTIFIERS_PLAN): each bundle ID with the
# groups and containers its entitlements list. For each one it creates any group or container
# that doesn't exist yet, then adds the missing ones to the App ID, keeping every group and
# container already on it. Nothing is removed or deleted.
#
# Needs APPLE_ID, FASTLANE_SESSION (from `fastlane spaceauth -u you@example.com`) and TEAM_ID.
# Run inside fastlane so spaceship is loaded (the workflow loads it from a throwaway Fastfile).
# It writes "done" or "no_session" to the file in PORTAL_RESULT; an exception means it failed.
require 'json'
require 'spaceship'

result_file = ENV.fetch('PORTAL_RESULT')
plan = JSON.parse(File.read(ENV.fetch('IDENTIFIERS_PLAN')))
if plan.empty?
  File.write(result_file, 'done')
  return
end

apple_id = ENV['APPLE_ID'].to_s
if apple_id.empty? || ENV['FASTLANE_SESSION'].to_s.empty?
  puts('No APPLE_ID / FASTLANE_SESSION secrets, so App Groups and iCloud containers are not set up')
  File.write(result_file, 'no_session')
  return
end

client = Spaceship::PortalClient.new
client.user = apple_id
valid = begin
  client.has_valid_session
rescue StandardError => e
  puts("Couldn't check the Apple ID session: #{e.class}")
  false
end
unless valid
  puts('FASTLANE_SESSION has expired or is not valid (make a new one with fastlane spaceauth)')
  File.write(result_file, 'no_session')
  return
end
client.team_id = ENV.fetch('TEAM_ID')
Spaceship::Portal.client = client

def display_name(identifier)
  # The portal only takes letters, numbers and spaces in names.
  identifier.gsub(/[^A-Za-z0-9 ]/, ' ').squeeze(' ').strip[0, 50]
end

summary = []
all_groups = nil
all_containers = nil
plan.each do |item|
  bundle_id = item['bundle_id']
  app = Spaceship::Portal.app.find(bundle_id)
  if app.nil?
    puts("::warning::App ID #{bundle_id} isn't on the Developer website; skipped")
    next
  end
  app = app.details

  groups = item['groups'] || []
  unless groups.empty?
    all_groups ||= Spaceship::Portal.app_group.all
    groups.each do |gid|
      next if all_groups.any? { |g| g.group_id == gid }
      created = Spaceship::Portal.app_group.create!(group_id: gid, name: display_name(gid))
      all_groups << created
      summary << "created App Group #{gid}"
    end
    current = (app.associated_groups || []).map(&:group_id)
    missing = groups - current
    unless missing.empty?
      wanted = (current + missing).uniq
      app = app.associate_groups(all_groups.select { |g| wanted.include?(g.group_id) })
      summary << "#{bundle_id}: added #{missing.join(', ')}"
    end
  end

  containers = item['icloud_containers'] || []
  next if containers.empty?
  all_containers ||= Spaceship::Portal.cloud_container.all
  containers.each do |cid|
    next if all_containers.any? { |c| c.identifier == cid }
    created = Spaceship::Portal.cloud_container.create!(identifier: cid, name: display_name(cid))
    all_containers << created
    summary << "created iCloud container #{cid}"
  end
  current = (app.associated_cloud_containers || []).map(&:identifier)
  missing = containers - current
  unless missing.empty?
    wanted = (current + missing).uniq
    app.associate_cloud_containers(all_containers.select { |c| wanted.include?(c.identifier) })
    summary << "#{bundle_id}: added #{missing.join(', ')}"
  end
end

puts(summary.empty? ? 'App Groups and iCloud containers already set up' : summary)
if ENV['GITHUB_STEP_SUMMARY'] && !summary.empty?
  File.open(ENV['GITHUB_STEP_SUMMARY'], 'a') do |f|
    f.puts("### App Groups and iCloud containers\n\n")
    summary.each { |line| f.puts("- #{line}") }
    f.puts
  end
end
File.write(result_file, 'done')
