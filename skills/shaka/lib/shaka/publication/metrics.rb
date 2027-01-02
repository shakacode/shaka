# frozen_string_literal: true

module Shaka
  # Groups workflow facts separately from a pull request's own evidence.
  module PublicationMetrics
    # One fold holds Shaka's full records of the work, so a reader sees only the short lines above it until they dig.
    DETAILS = '🤙 Shaka details'

    private

    # Only helper-owned metadata belongs here; caller-supplied details remain with the change's evidence.
    def metrics
      usage_detail = UsageDetails.new(@content['usage']).detail
      ['## Shaka metrics', "#{UsageEstimate.markdown(usage_detail)}#{ThroughputStats.took(throughput)}",
       *time_split, *skills_used.visible_line,
       details_block('summary' => DETAILS, 'body' => records(usage_detail).join("\n\n"))]
    end

    # The chat link (or chat name without an OS link) leads because returning maintainers reach for it first.
    def records(usage_detail)
      blocks = [*missing_values, details_block(usage_detail), *timings,
                provenance, details_block(@settings.detail), details_block(skills_used.detail), *task_history, *wip]
      [*chat_locator, *blocks]
    end

    # GitHub drops links to app addresses such as claude:// and codex://, so the address goes in a
    # code block, whose copy button takes it in one click. T3 Code has a web address, so it stays a link.
    # Hosts without an OS-openable chat link, such as Antigravity and Cursor, fall back to a copyable
    # chat name for quick search in the app.
    def chat_locator
      return [] unless wip_note

      if (address = wip_note.chat_link)
        address.start_with?('https:') ? web_link(address) : copy_block('Chat link', address)
      elsif (name = wip_note.chat_name)
        copy_block('Chat name', name, host: wip_note.host)
      else
        []
      end
    end

    def web_link(address)
      machine = wip_note.machine
      ["**[Open this chat in T3 Code](#{address})#{" on `#{machine}`" if machine}**"]
    end

    def copy_block(label, text, host: nil)
      machine = wip_note.machine
      fence = text.include?('```') ? '~~~' : '```'
      heading = [label, ("in `#{host}`" if host), ("on `#{machine}`" if machine)].compact.join(' ')
      ["**#{heading}:**\n\n#{fence}text\n#{text}\n#{fence}"]
    end

    # The note is optional because it disappears once GitHub confirms the outcome.
    def wip = wip_note ? [details_block(wip_note.detail)] : []

    def wip_note
      return unless (spec = @content['wip'])

      info = { environment: @environment, disclosure: @content['wip_disclosure'], pull: @pull, host_name: @host_name }
      @wip_note ||= WipDetails.new(spec, path_redaction: @settings.path_redaction, session: info)
    end

    def provenance_spec
      @content.fetch('provenance') { raise Error, 'Publication description requires execution provenance.' }
    end

    # The current head's intervals open the Timings section. With a timings comment, the rest of it lives there.
    def timings
      @timings ||= TimingsDetails.for(@timeline, @settings.time_zone, comment: timings_comment).map do |item|
        details_block(item.merge('body' => "#{ThroughputStats.line(throughput)}\n\n#{item['body']}"))
      end
    end

    # Only the helper's timeline names the comment; without it the description keeps every timing, as before.
    def timings_comment = @content['timings_comment']

    def time_split
      return [] unless @timeline && timings_comment

      [TimingsDetails.new(@timeline, time_zone: @settings.time_zone).time_line(timings_comment)].compact
    end

    def missing_values
      detail = MissingValues.detail(throughput, @content, timings: timings.any?)
      detail ? [details_block(detail)] : []
    end

    def throughput = @throughput ||= ThroughputStats.state(@content, @timeline, @pull)

    # The table and the history both show the recommendation the history kept.
    def provenance
      spec = ProvenanceRecommendation.resolve(@pull, provenance_spec).spec
      execution = ExecutionProvenance.new(spec, workflow_version: @workflow_version, pull: @pull)
      detail = execution.detail
      return details_block(detail) unless @pull

      history = ProvenanceHistory.carry(@pull, execution.entry)
      body = [detail['body'], ProvenanceHistory.section(history), ProvenanceHistory.marker(history)].compact
      details_block(detail.merge('body' => body.join("\n\n")))
    end

    def skills_used
      @skills_used ||= SkillsUsed.new(skill_records, matched: @content[SkillRevisions::MATCHED])
    end

    # One entry per supplied record, in order, with any revision the pull request or the installed copy supplies.
    def skill_records
      @skill_records ||= begin
        kept = KeptSkillRevisions.resolve(@pull, SkillsUsed.new(@content['skills_used']).checked).records
        SkillRevisions.fill(kept, @content[SkillRevisions::FOUND])
      end
    end

    def task_history
      body = @content['task_history']
      body.nil? ? [] : [details_block('summary' => 'Task history', 'body' => body)]
    end
  end
end
