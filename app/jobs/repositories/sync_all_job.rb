module Repositories
  class SyncAllJob < ApplicationJob
    queue_as :default

    def perform
      RepositorySource.where.not(source_type: "bundled_sample").find_each do |source|
        source.sync!
      rescue StandardError => e
        Rails.logger.warn("[Repositories::SyncAllJob] Failed syncing source #{source.id}: #{e.message}")
      end
    end
  end
end
