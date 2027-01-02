# frozen_string_literal: true

require_relative '../lib/shaka/ruby_requirement'
require_relative '../lib/shaka/usage/cursor_usage'

exit Shaka::CursorUsage.persist($stdin.binmode.read)
