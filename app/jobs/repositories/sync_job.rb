module Repositories
  class SyncJob < ApplicationJob
    queue_as :default

    def perform(repository_source_id)
      source = RepositorySource.find_by(id: repository_source_id)
      return unless source

      source.sync!
    end
  end
end
