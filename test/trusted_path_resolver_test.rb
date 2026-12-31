# frozen_string_literal: true

require_relative 'test_helper'
require 'shaka/trusted_path_resolver'

class TrustedPathResolverTest < Minitest::Test
  SHA = ('a' * 40).freeze
  HEADER = "100644 blob #{SHA}\t".freeze

  def test_compares_path_bytes_even_with_a_non_utf8_sibling
    output = "#{HEADER}bad-\xff\0#{HEADER}café\tfile\0"
    assert_equal %w[100644 blob], resolver(output).entry("café\tfile")
    assert_nil resolver(output).entry('absent')
  end

  def test_rejects_a_damaged_listing_before_caching_it
    valid = "#{HEADER}config.yml\0"
    damaged = valid.sub('config.yml', "\0\0nfig.yml")
    reader = resolver(damaged, valid)
    Shaka::Configuration::GitMemo.enable

    error = assert_raises(Shaka::Error) { reader.entry('config.yml') }
    assert_includes error.message, 'ls-tree'
    assert_equal %w[100644 blob], reader.entry('config.yml')
  ensure
    Shaka::Configuration::GitMemo.disable
  end

  def test_distinguishes_empty_trees_from_truncated_or_nameless_entries
    assert_nil resolver('').entry('config.yml')
    ["#{HEADER}config.yml", "#{HEADER}\0", "config.yml\0"].each do |output|
      assert_raises(Shaka::Error) { resolver(output).entry('config.yml') }
    end
  end

  private

  def resolver(*outputs)
    success = Struct.new(:success?).new(true)
    git = ->(*) { [outputs.shift, '', success] }
    Shaka::TrustedPathResolver.new(root: '.', sha: SHA, git:)
  end
end
