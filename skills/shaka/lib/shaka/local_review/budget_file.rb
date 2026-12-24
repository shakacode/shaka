# frozen_string_literal: true

require 'json'
require_relative '../error'

module Shaka
  # A task's reviewer-start limit, kept in the directory its ledgers share. A rebase or base change
  # needs a new ledger there, so earlier starts still count. Every start takes this file's lock first.
  class LocalReviewBudgetFile
    NAME = 'task-budget.json'

    def initialize(ledger_path)
      raise Error, "--ledger #{NAME} is reserved for the task's review budget; name another file." if
        File.basename(ledger_path).casecmp?(NAME)

      @directory = File.dirname(ledger_path)
      @path = File.join(@directory, NAME)
    end

    def locked
      File.open("#{@path}.lock", File::RDWR | File::CREAT, 0o600) do |lock|
        lock.flock(File::LOCK_EX)
        yield
      end
    end

    # The caller validates the record, so a present but empty one is refused instead of read as no limit.
    def read
      return unless File.exist?(@path)

      JSON.parse(File.read(@path, encoding: 'UTF-8')) || {}
    end

    def write(record)
      temporary = "#{@path}.#{Process.pid}.tmp"
      File.write(temporary, "#{JSON.pretty_generate(record)}\n", perm: 0o600)
      File.rename(temporary, @path)
    end

    # Starts made before the task had a shared limit, across every ledger in the directory.
    def earlier_starts = ledgers.sum(&:recorded_starts)

    private

    # A ledger's lock file sits beside it; copies and other JSON files have none.
    def ledgers
      names = Dir.children(@directory).filter_map { |name| name.delete_suffix('.lock') if name.end_with?('.lock') }
      paths = (names - [NAME]).map { |name| File.join(@directory, name) }
      paths.select { |path| File.file?(path) }.map { |path| LocalReviewLedger.new(path) }
    end
  end
end
