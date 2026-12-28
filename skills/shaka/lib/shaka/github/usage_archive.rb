# frozen_string_literal: true

require 'digest'
require 'json'
require 'uri'
require_relative '../usage/usage_records'
require_relative 'usage_archive_storage'
require_relative 'usage_archive_references'
require_relative '../publication/throughput_line'

module Shaka
  # Keeps accounting bytes in same-PR comments when usage outgrows a description.
  class UsageArchive
    include UsageArchiveStorage
    include UsageArchiveReferences

    LIMIT = 65_536
    CHUNK_SIZE = 48_000
    PREFIX = '<!-- shaka:usage-archive '
    END_MARK = '<!-- shaka:usage-archive:end -->'
    REFERENCES = /#{Regexp.escape(PREFIX)}([^\n]*) -->\n(.*?)#{Regexp.escape(END_MARK)}/m
    HEADER = 'Usage accounting archive. ' \
             "Keep this comment: later description updates verify its checksum.\n\n"
    DETAILS_OPEN = "<details>\n<summary>Archived usage data</summary>\n\n"
    DETAILS_CLOSE = "\n</details>\n"
    COMMENT_PREFIX = /\A🤖 [^\r\n]+\n\n#{Regexp.escape(HEADER)}/
    PAYLOAD = %r{```base64\n([A-Za-z0-9+/=]+)\n```\n}
    LEGACY_COMMENT = /#{COMMENT_PREFIX}#{PAYLOAD}\z/
    COLLAPSED_COMMENT = /#{COMMENT_PREFIX}#{Regexp.escape(DETAILS_OPEN)}#{PAYLOAD}#{Regexp.escape(DETAILS_CLOSE)}\z/
    CHUNKS = /.{1,#{CHUNK_SIZE}}/o

    Plan = Struct.new(:preview, :writer) do
      def publish = writer.call
    end

    def initialize(github)
      @github = github
      @references = {}
    end

    # Planning checks the final size without writing comments. Rendering and the
    # original body/head check must succeed before the caller publishes this plan.
    def prepare(body, writer: nil)
      return Plan.new(body, -> { body }) if body.length <= LIMIT

      identify_writer(body, writer)
      references, publish = planned_references(records(body))
      preview = replace(body, references)
      check_preview(preview)
      Plan.new(preview, -> { replace(body, publish.call) })
    end

    # Restore before carry/deduplication. Comments are mutable; a link alone is
    # never accounting evidence. Reading is restricted to this PR's API comments.
    def expand(body)
      @read = {}
      body = body.gsub("\r\n", "\n") if body.include?("\r\n")
      region = checked_region(body)
      return body unless region&.include?(PREFIX)

      expanded = expand_region(region)
      Publishing.without_archive_guard(replace_region(body, region, expanded))
    rescue IndexError, JSON::ParserError, ArgumentError
      raise Error, 'Usage archive is missing or malformed; restore it before publishing.'
    end

    # Status and polish can check the inventory without fetching the archived comments.
    def checked_region(body)
      region = Publishing.managed_region(body)
      check_archive_format(body, region)
      check_references(region) if region&.include?(PREFIX)
      region
    end

    private

    def expand_region(region)
      expanded = region.gsub(REFERENCES) { restore(Regexp.last_match[1], Regexp.last_match[2]) }
      expanded.sub(UsageArchiveReferences::INVENTORY, '')
    end

    def check_preview(preview)
      raise Error, 'Body exceeds GitHub\'s 65536-character limit after archiving usage.' if preview.length > LIMIT
    end

    def check_references(region)
      refs = region.scan(REFERENCES).map { |json, _display| reference(json) }
      unless refs.size == region.scan(PREFIX).size && refs.size == region.scan(END_MARK).size
        raise Error, 'Malformed usage archive reference.'
      end

      check_inventory(region, refs)
    end

    def restore(json, visible)
      ref = reference(json)
      stored = read(ref)
      blocks = indices(ref).map { |index| stored.fetch(index) }
      # A grouped reference shows no report text, so it may only restore records with none to show.
      changed = display(blocks, ref) != visible || (ref.key?('records') && !blocks.all? { |block| hidden?(block) })
      raise Error, 'Archived usage display changed; restore it before publishing.' if changed

      blocks.join(SEPARATOR)
    end

    def records(body)
      region = Publishing.managed_region(body)
      return [] unless region

      UsageRecords.parsed_blocks(region).filter_map do |block, fields|
        block if fields && UsageRecordShape.report_shape?(block)
      end.uniq
    end

    def inner(block) = block.sub(/\A[^\n]*\n/, '').delete_suffix(UsageRecords::END_MARK)

    def replace(body, references)
      region = Publishing.managed_region(body)
      inventory = []
      compact = runs(region, references).map do |gap, blocks, ref|
        next gap + blocks.join(SEPARATOR) unless ref

        inventory << ref
        "#{gap}#{PREFIX}#{JSON.generate(ref)} -->\n#{display(blocks, ref)}#{END_MARK}"
      end
      Publishing.with_archive_guard(replace_region(body, region, inventory_line(inventory) + compact.join))
    end

    def replace_region(body, region, replacement)
      body.sub("#{Publishing::OPEN_MARK}#{region}#{Publishing::CLOSE_MARK}") do
        "#{Publishing::OPEN_MARK}#{replacement}#{Publishing::CLOSE_MARK}"
      end
    end

    # A single-record reference repeats its report; a grouped one holds table records that render nothing.
    def display(blocks, ref)
      links = ref.fetch('comments').map.with_index do |id, index|
        "[part #{index + 1}](#issuecomment-#{id})"
      end.join(', ')
      shown = ref.key?('record') ? "#{inner(blocks.first)}\n" : ''
      "#{shown}Usage archive: #{links}. SHA256: `#{ref.fetch('sha256')}`.\n"
    end
  end
end
