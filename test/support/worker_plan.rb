# frozen_string_literal: true

require 'fileutils'
require 'json'
require 'open3'

# Splits test classes among bin/run-tests shards and hands a shard's classes to its workers. With class
# times recorded by an earlier run, the longest class goes first to the least-loaded shard, so shards
# finish close together. Without a record, shard N keeps every Nth class by name. Every worker computes
# the same split and order from the same snapshot, and takes its classes from that order by number, so
# each class runs in exactly one shard and one worker.
module WorkerPlan
  SHARD = %r{\A([1-9]\d*)/([1-9]\d*)\z}
  LONG = 1

  module_function

  def parse_shard(spec)
    return [1, 1] if spec.nil? || spec.empty?

    match = SHARD.match(spec.to_s)
    index, total = match.captures.map(&:to_i) if match
    return [index, total] if index && index <= total

    raise ArgumentError, "Invalid shard #{spec.inspect}; expected INDEX/TOTAL with 1 <= INDEX <= TOTAL"
  end

  def shard(names, index, total, seconds)
    unless total.is_a?(Integer) && index.is_a?(Integer) && total >= 1 && index.between?(1, total)
      raise ArgumentError, "Invalid shard #{index}/#{total}"
    end
    return names.sort if total == 1

    assign(names, total, seconds).fetch(index - 1)
  end

  def assign(names, shards, seconds)
    names = names.sort
    if names.none? { seconds.key?(it) }
      return Array.new(shards) { |shard| names.select.with_index { |_, i| i % shards == shard } }
    end

    # A class the record lacks, such as a new one, counts as an average class.
    estimate = average(names, seconds)
    balance(names.to_h { [it, seconds.fetch(it, estimate)] }, shards)
  end

  # Classes that take over a second go first, longest first, so no long one starts last. The seed shuffles
  # the rest, so tests that depend on what ran before them still show up.
  def order(names, seconds, random)
    long, rest = names.sort.partition { seconds.fetch(it, 0) > LONG }
    long.sort_by { [-seconds[it], it] } + rest.shuffle(random:)
  end

  def average(names, seconds) = names.filter_map { seconds[it] }.then { it.sum / it.size }

  def balance(estimates, shards)
    loads = Array.new(shards, 0.0)
    shares = Array.new(shards) { [] }
    estimates.sort_by { |name, value| [-value, name] }.each do |name, value|
      shard = loads.each_index.min_by { [loads[it], it] }
      loads[shard] += value
      shares[shard] << name
    end
    shares
  end

  # The position of the next class nobody has taken. The lock keeps two workers from taking the same one.
  def take(path)
    File.open(path, 'r+') do |file|
      file.flock(File::LOCK_EX)
      position = file.read.to_i
      file.rewind
      file.write(position + 1)
      position
    end
  end

  # Kept in the repository's shared Git directory, so every worktree of a clone reuses it.
  def record_path(root)
    chosen = ENV.fetch('SHAKA_TEST_DURATIONS', '')
    return chosen unless chosen.empty?

    # Git prints the directory relative to root unless it is elsewhere; --path-format needs Git 2.31.
    common, status = Open3.capture2('git', '-C', root, 'rev-parse', '--git-common-dir', err: File::NULL)
    File.join(File.expand_path(common.strip, root), 'shaka-test-durations.json') if status.success?
  rescue SystemCallError # No git: run without a record.
    nil
  end

  def read(path)
    times = path && File.exist?(path) ? JSON.parse(File.read(path)) : {}
    times.is_a?(Hash) ? times.select { |name, value| name.is_a?(String) && value.is_a?(Numeric) } : {}
  rescue JSON::ParserError, SystemCallError
    {}
  end

  # A whole-suite run replaces the record; a partial run updates only the classes it ran.
  def write(path, seconds, whole:)
    return unless path

    times = (whole ? {} : read(path)).merge(seconds.reject { |name, _| name.empty? })
    write_atomic(path, times)
  rescue SystemCallError
    nil
  end

  def merge(paths, output, expected: nil)
    if expected && paths.size != expected
      raise ArgumentError, "Expected #{expected} shard duration files, got #{paths.size}"
    end

    merged = paths.each_with_object({}) { |path, acc| acc.merge!(read_strict(path)) }
    write_atomic(output, merged)
  end

  def read_strict(path)
    parsed = JSON.parse(File.read(path))
    raise ArgumentError, "Shard durations must be a JSON object: #{path}" unless parsed.is_a?(Hash)

    parsed.each_with_object({}) do |(name, value), entries|
      next if name == ''
      raise ArgumentError, "Invalid duration entry #{name.inspect} in #{path}" unless valid_duration?(name, value)

      entries[name] = value.round(3)
    end
  end

  def valid_duration?(name, value)
    name.is_a?(String) && value.is_a?(Numeric) && value.finite? && value >= 0
  end

  def write_atomic(path, times)
    FileUtils.mkdir_p(File.dirname(path))
    temporary = "#{path}.#{Process.pid}"
    File.write(temporary, JSON.generate(times.sort.to_h))
    File.rename(temporary, path)
  rescue SystemCallError
    FileUtils.rm_f(temporary) if temporary
    raise
  end
end
