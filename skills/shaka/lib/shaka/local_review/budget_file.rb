# frozen_string_literal: true

require 'json'
require_relative '../error'

module Shaka
  # A task's count of reviewer starts and any limit on it, kept in the directory its ledgers share. A rebase
  # or base change needs a new ledger there, so earlier starts still count. Every start takes this file's lock first.
  class LocalReviewBudgetFile
    NAME = 'task-budget.json'

    def self.check_ledger_name!(ledger_path)
      raise Error, "A --ledger name starting with #{NAME} is reserved for the task's review budget; choose another." if
        File.basename(ledger_path).downcase.start_with?(NAME)
    end

    def initialize(ledger_path)
      @path = File.join(File.dirname(ledger_path), NAME)
    end

    def locked
      File.open("#{@path}.lock", File::RDWR | File::CREAT, 0o600) do |lock|
        lock.flock(File::LOCK_EX)
        yield
      end
    end

    # Without a limit the record holds only the count, so any other field means a limit was lost.
    # LocalReviewBudget checks a record that has a limit.
    def read
      return { 'used' => 0 } unless File.exist?(@path)

      record = JSON.parse(File.read(@path, encoding: 'UTF-8'))
      raise Error, LocalReviewBudget::INVALID unless valid?(record)

      record
    end

    def write(record)
      temporary = "#{@path}.#{Process.pid}.tmp"
      File.write(temporary, "#{JSON.pretty_generate(record)}\n", perm: 0o600)
      File.rename(temporary, @path)
    end

    private

    def valid?(record)
      record.is_a?(Hash) && record['used'].is_a?(Integer) && !record['used'].negative? &&
        (record.key?('limit') || record.keys == ['used'])
    end
  end
end
