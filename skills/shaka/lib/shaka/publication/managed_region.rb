# frozen_string_literal: true

module Shaka
  # Shares the publication markers and their read boundary across description consumers.
  module Publishing
    OPEN_MARK = '<!-- shaka:begin -->'
    CLOSE_MARK = '<!-- shaka:end -->'
    # Older writers reject the extra opener instead of overwriting accounting they cannot read.
    # The text stays the same for every archive format: new text would hide the region from older
    # readers. A reference's shape tells archive formats apart.
    ARCHIVE_GUARD = "#{CLOSE_MARK}\n<!-- shaka:usage-archive:v2; update Shaka; " \
                    "do not remove this guard or archive references -->\n#{OPEN_MARK}".freeze

    def self.without_archive_guard(body) = body.sub(ARCHIVE_GUARD, CLOSE_MARK)
    def self.with_archive_guard(body) = body.sub(CLOSE_MARK, ARCHIVE_GUARD)

    # Only text between one opening and one later closing marker is the helper's own.
    def self.managed_region(body)
      text = without_archive_guard(body.to_s)
      return unless text.scan(OPEN_MARK).one? && text.scan(CLOSE_MARK).one?

      open = text.index(OPEN_MARK)
      close = text.index(CLOSE_MARK)
      text[(open + OPEN_MARK.length)...close] if open < close
    end

    # This account's timings comment, when the description command listed it and it carries the hidden timing lines.
    # The comment is the helper's own, so all of it is read.
    def self.timings_comment(pull)
      body = pull['shaka_timings_comment'].to_s.gsub("\r\n", "\n")
      body if body.match?(/^<!-- timeline-steps \{/)
    end

    # The text holding an earlier update's hidden timing lines: the timings comment, or the description's own region,
    # where updates kept them before they moved to the comment.
    def self.timings_text(pull) = timings_comment(pull) || managed_region(pull['body']).to_s
  end
end
