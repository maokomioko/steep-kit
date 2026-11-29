require 'digest'
require 'fileutils'
require 'json'
require 'open3'
require 'pathname'

if __FILE__ == $PROGRAM_NAME
  source = Pathname(ARGV.fetch(0)).realpath
  destination = Pathname(ARGV.fetch(1)).expand_path
  abort('The snapshot destination must not exist') if destination.exist?

  listing, status = Open3.capture2('git', 'ls-files', '-z', '--cached', '--others', '--exclude-standard', chdir: source)
  abort('Could not list the host sources') unless status.success?

  special = %w[Steepfile .steep-kit.yml config/steep_kit.yml config/steep-kit.yml rbs_collection.yaml rbs_collection.lock.yaml]
  paths = listing.split("\0").uniq
  paths.select! { |path| %w[.rb .rbs .rake .ru].include?(File.extname(path)) || special.include?(path) }
  paths.sort!
  digest = Digest::SHA256.new
  destination.mkpath
  paths.each do |relative|
    path = source.join(relative)
    next unless path.file?

    content = path.binread
    target = destination.join(relative)
    target.dirname.mkpath
    target.binwrite(content)
    digest << relative << "\0" << content << "\0"
  end
  collection = source.join('.gem_rbs_collection')
  FileUtils.cp_r(collection, destination.join(collection.basename)) if collection.exist?
  head, = Open3.capture2('git', 'rev-parse', 'HEAD', chdir: source)
  metadata = {
    root: destination.to_s,
    source_head: head.strip,
    corpus_sha256: digest.hexdigest,
    files: paths.size
  }
  destination.join('.steep-kit-benchmark.json').write("#{JSON.pretty_generate(metadata)}\n")
  puts JSON.pretty_generate(metadata)
end
