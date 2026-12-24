# frozen_string_literal: true

require 'json'
require_relative '../error'

module Shaka
  # A task's reviewer-start limit, kept in the directory its ledgers share. A rebase or base change
  # needs a new ledger there, so earlier starts still count. Every start takes this file's lock first.
  class LocalReviewBudgetFile
    NAME = 'task-budget.json'

    def initialize(ledger_path)
      raise Error, "A --ledger name starting with #{NAME} is reserved for the task's review budget; choose another." if
        File.basename(ledger_path).downcase.start_with?(NAME)

      @ledger_path = ledger_path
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

    # The task's ledgers besides this one, whose lock the caller holds. A ledger's lock file sits
    # beside it; copies and other JSON files have none.
    def other_ledgers
      names = Dir.children(@directory).filter_map { |name| name.delete_suffix('.lock') if name.end_with?('.lock') }
      paths = (names - [NAME]).map { |name| File.join(@directory, name) }
      others = paths.reject { |path| File.identical?("#{path}.lock", "#{@ledger_path}.lock") }
      others.select { |path| File.file?(path) }.map { |path| LocalReviewLedger.new(path) }
    end
  end
end
