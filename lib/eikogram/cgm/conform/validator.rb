# frozen_string_literal: true

module Eikogram
  module Cgm
    module Conform
      # Runs the WebCGM 2.1 profile checks and adapts the findings to the
      # lens_core diagnostics v1 report.
      module Validator
        # Clear-text metafiles (ISO/IEC 8632-4) start with a BEGMF element,
        # after any whitespace or % ... % comments.
        CLEAR_TEXT_START = /\A(?:[ \t\r\n\f\v]|%[^%]*%)*BEGMF\b/i

        class << self
          def call(input, timestamp: nil)
            LensReport.call(check(input), timestamp: timestamp)
          end

          # The internal validation report (WebCGM::ValidationReport).
          def check(input)
            WebCGM.validate(document_for(input))
          end

          private

          def document_for(input)
            return input if input.is_a?(Eikogram::Cgm::Document)

            parse(input.to_s.b)
          end

          def parse(bytes)
            if bytes.match?(CLEAR_TEXT_START)
              Eikogram::Cgm.parse_cleartext(bytes)
            else
              Eikogram::Cgm.parse(bytes)
            end
          end
        end
      end
    end
  end
end
