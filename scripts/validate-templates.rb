#!/usr/bin/env ruby
# validate-templates.rb - repository hygiene checks for the templates. Exit 1 on any problem.
#   1. path is templates/<type>/<identifier>/<versionLabel>.yaml and matches the file's own template: block
#   2. every template is in policies/catalog.json (approved or deprecated), and nothing in the catalog is missing a file
#   3. every nested templateRef inside a template is account-scoped, PINNED (versionLabel + gitBranch) and exists in this repo
#   4. no secrets/ids that must not live in a public repo (account id pattern, tokens)
require 'yaml'
require 'json'

root = File.expand_path('..', __dir__)
catalog = JSON.parse(File.read(File.join(root, 'policies/catalog.json')))['catalog']['templates']
errors = []
found = {}

def each_ref(node, &blk)
  case node
  when Hash
    blk.call(node['template']) if node['template'].is_a?(Hash) && node['template']['templateRef']
    node.each_value { |v| each_ref(v, &blk) }
  when Array then node.each { |v| each_ref(v, &blk) }
  end
end

files = Dir[File.join(root, 'templates/*/*/*.yaml')].sort
files.each do |f|
  rel = f.sub("#{root}/", '')
  t = YAML.load_file(f)['template'] or (errors << "#{rel}: no top-level template: key"; next)
  type, id, ver = rel.split('/')[1], rel.split('/')[2], File.basename(f, '.yaml')
  errors << "#{rel}: identifier is '#{t['identifier']}', folder says '#{id}'" unless t['identifier'] == id
  errors << "#{rel}: versionLabel is '#{t['versionLabel']}', file name says '#{ver}'" unless t['versionLabel'] == ver
  errors << "#{rel}: type is '#{t['type']}', folder says '#{type}'" unless t['type'].to_s.downcase == type
  key = "account.#{id}"
  found[key] ||= []
  found[key] << ver
  entry = catalog[key]
  if entry.nil? then errors << "#{rel}: '#{key}' is not in policies/catalog.json"
  elsif !(entry['approved_versions'] + entry['deprecated_versions']).include?(ver)
    errors << "#{rel}: version #{ver} is in neither approved nor deprecated list of #{key}"
  end
  each_ref(t) do |r|
    ref = r['templateRef']
    errors << "#{rel}: nested template '#{ref}' is not account-scoped" unless ref.start_with?('account.')
    want = JSON.parse(File.read(File.join(root, 'policies/catalog.json')))['catalog']['git_ref']
    errors << "#{rel}: nested template '#{ref}' must set gitBranch: #{want}" unless r['gitBranch'] == want
    if r['versionLabel'].to_s.empty? || r['versionLabel'].to_s =~ /stable|<\+/i
      errors << "#{rel}: nested template '#{ref}' is not pinned (versionLabel '#{r['versionLabel']}')"
    elsif !File.exist?(File.join(root, "templates/*/#{ref.sub('account.', '')}/#{r['versionLabel']}.yaml").then { |g| Dir[g].first || '' })
      errors << "#{rel}: nested template '#{ref}' #{r['versionLabel']} does not exist in this repo"
    end
  end
  body = File.read(f)
  errors << "#{rel}: looks like it contains a token or account id" if body =~ /pat\.[A-Za-z0-9_-]{16,}\.|ghp_[A-Za-z0-9]{20,}|accountIdentifier=[A-Za-z0-9_-]{20,}/
end

catalog.each do |key, entry|
  (entry['approved_versions'] + entry['deprecated_versions']).each do |v|
    errors << "catalog: #{key} #{v} has no file under templates/" unless (found[key] || []).include?(v)
  end
end

if errors.empty?
  puts "OK: #{files.size} templates valid, catalog consistent, nested refs pinned"
else
  puts errors.map { |e| "  - #{e}" }
  puts "#{errors.size} problem(s)"
  exit 1
end
