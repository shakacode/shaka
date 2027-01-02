# frozen_string_literal: true

require 'json'
require_relative '../../skills/shaka/lib/shaka/post_implementation/packet'

# Materialize only reviewed description excerpts. The scoring fields never enter packet().
module RiskCases
  module_function

  def build(directory, source: __dir__)
    pairs = sources(source)
    packets = pairs.to_h do |row, excerpt|
      [filename(row, excerpt), JSON.pretty_generate(packet(excerpt.fetch('description'))) << "\n"]
    end
    raise ArgumentError, 'Duplicate case' unless packets.size == pairs.size

    Dir.mkdir(directory)
    packets.each { |name, bytes| File.binwrite(File.join(directory, name), bytes) }
  end

  def sources(source)
    rows = read_rows(source, 'v2.jsonl')
    descriptions = read_rows(source, 'v2-descriptions.jsonl')
    raise ArgumentError, 'Inconsistent case count' unless rows.size == descriptions.size

    rows.zip(descriptions)
  end

  def read_rows(source, name)
    File.foreach(File.join(source, name), encoding: 'UTF-8').map { |line| JSON.parse(line) }
  end

  def filename(row, excerpt)
    pr = row.fetch('pr')
    name = "k#{pr}.json"
    unless pr.is_a?(Integer) && row.fetch('id') == "k#{pr}" && row.fetch('packet') == "packets/v2/#{name}" &&
           [pr, row.fetch('head')] == excerpt.values_at('pr', 'head')
      raise ArgumentError, "Mismatched source or packet for PR #{pr}"
    end

    name
  end

  def sections(description)
    description.gsub("\r\n", "\n").split(/^## /).drop(1).to_h { |part| part.split("\n", 2) }
  end

  def packet(description)
    parts = sections(description)
    content = {
      'summary' => parts.fetch('Summary').strip.lines.first&.strip,
      'intent' => intent(parts.fetch('Intent').partition('<details>').first),
      'verification' => verification_fields(parts.fetch('Verification')),
      'checkpoint' => { 'audience' => 'Shaka users and contributors.', 'repair_history' => 'Not recorded.' }
    }
    Shaka::PostImplementationPacket.build(content)
    content
  end

  def intent(text)
    fields = text.scan(/^\*\*(Why|Safe because|Scope):\*\* (.+)$/).to_h
    fields.transform_keys! { |label| label.downcase.tr(' ', '_') }
    fields['scope'] = fields.fetch('scope').sub(%r{ \(\d+ files?, \+\d+ / −\d+ lines\)\z}, '')
    fields
  end

  def verification_fields(text)
    opening, _, evidence = text.partition('<summary>Evidence and limitations</summary>')
    check = evidence.strip.lines.first
    raise ArgumentError, 'Expected verification bullet' unless check&.start_with?('- ')

    { 'checks' => [check.delete_prefix('- ').strip],
      'not_verified' => opening[/^\*\*Not verified:\*\* (.+)$/, 1] || 'No gap recorded in the description.' }
  end
end

if $PROGRAM_NAME == __FILE__
  abort 'Usage: ruby eval/risk-replay/build.rb NEW_DIRECTORY' unless ARGV.one?
  RiskCases.build(ARGV.first)
end
