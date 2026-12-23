# frozen_string_literal: true

# Classifies test files into execution tiers for `bin/run-tests --fast` and `--tier NAME`.
# Default `bin/run-tests` (and hosted CI) runs every test; `--changed` always selects across all
# tiers so editing an infrequent subsystem still runs its tests locally.
module TestTiers
  INFREQUENT = {
    'eval' => %w[test/*evaluation*_test.rb test/*harbor*_test.rb],
    'release' => %w[test/release_*_test.rb test/package_release_install_test.rb],
    'private' => %w[test/private_*_test.rb],
    'windows' => %w[test/*windows*_test.rb],
    'install-matrix' => %w[test/install_scenarios_test.rb test/install_repair_test.rb test/official_*_test.rb]
  }.freeze

  NAMES = (%w[all fast infrequent] + INFREQUENT.keys).freeze

  module_function

  def valid?(name) = NAMES.include?(name)

  def select(files, tier, root:)
    return files if tier.nil? || tier == 'all'
    return filter_infrequent(files, root, keep: tier == 'infrequent') if %w[fast infrequent].include?(tier)

    select_subsystem(files, tier, root)
  end

  def filter_infrequent(files, root, keep:)
    infrequent = infrequent_set(root)
    files.select { |file| infrequent.include?(relative(file, root)) == keep }
  end

  def select_subsystem(files, tier, root)
    patterns = INFREQUENT.fetch(tier) { raise ArgumentError, "Unknown test tier #{tier.inspect}" }
    matched = expand_patterns(patterns, root)
    files.select { |file| matched.include?(relative(file, root)) }
  end

  def summary(root:)
    all = Dir.glob('test/**/*_test.rb', base: root)
    infrequent = infrequent_set(root)
    rows = [
      ['fast', all.count { |file| !infrequent.include?(file) }],
      ['infrequent', all.count { |file| infrequent.include?(file) }]
    ]
    INFREQUENT.each { |name, patterns| rows << ["  #{name}", expand_patterns(patterns, root).size] }
    rows << ['all', all.size]
  end

  def infrequent_set(root)
    INFREQUENT.values.flatten.each_with_object(Set.new) { |pattern, set| set.merge(Dir.glob(pattern, base: root)) }
  end

  def expand_patterns(patterns, root)
    patterns.each_with_object(Set.new) { |pattern, set| set.merge(Dir.glob(pattern, base: root)) }
  end

  def relative(file, root)
    prefix = "#{File.expand_path(root)}/"
    File.expand_path(file).delete_prefix(prefix)
  end
end
