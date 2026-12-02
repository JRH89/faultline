module Ai
  class ProviderError < StandardError
    attr_reader :credit_exhausted

    def initialize(message = nil, credit_exhausted: false)
      @credit_exhausted = credit_exhausted
      super(message)
    end

    def credit_exhausted?
      @credit_exhausted
    end
  end
end
