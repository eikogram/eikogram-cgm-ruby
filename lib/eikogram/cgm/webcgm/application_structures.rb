# frozen_string_literal: true

module Eikogram
  module Cgm
    module WebCGM
      # WebCGM 2.1 section 3.2. An APS has an attribute list followed by
      # a body. Each nested APS has its own attributes and body delimiter.
      class ApplicationStructures
        Frame = Struct.new(:type, :offset, :attributes, :body) do
          def repeated?(name)
            attributes[name] && !%w[linkuri name].include?(name)
          end
        end

        OBJECT_ATTRIBUTES = %w[region viewcontext linkuri screentip name
                               visibility interactivity].freeze
        TEXT_ATTRIBUTES = (OBJECT_ATTRIBUTES + %w[content]).freeze
        ATTRIBUTES = {
          "grobject" => OBJECT_ATTRIBUTES,
          "para" => TEXT_ATTRIBUTES,
          "subpara" => TEXT_ATTRIBUTES,
          "grnode" => [].freeze,
          "layer" => %w[layername layerdesc visibility interactivity].freeze,
        }.freeze

        def initialize(&error)
          @error = error
          @stack = []
          @ids = {}
        end

        def check(element, in_body:)
          @offset = element.offset
          case [element.element_class, element.identifier]
          when [0, 3], [0, 5] then finish
          when [0, 21], [0, 22], [0, 23], [9, 1]
            return error("#{element.name} outside picture body") unless in_body

            check_aps(element)
          else
            check_graphics(element) if in_body
          end
        end

        def finish
          @stack.each do |frame|
            @error.call(frame.offset, "missing END APPLICATION STRUCTURE")
          end
          @stack.clear
          @ids.clear
          @layered = nil
        end

        private

        def check_graphics(element)
          case element.element_class
          when 4 then check_content
          # Controls and graphical attributes can set picture state outside
          # a layer, but inside an APS they belong in its body.
          when 3, 5 then check_content unless @stack.empty?
          end
        end

        def check_aps(element)
          return error("malformed #{element.name}") if element.decode_error

          case element.identifier
          when 21 then open_structure(element.parameters)
          when 22 then begin_body
          when 23 then close_structure
          when 1 then attribute(element.parameters)
          end
        end

        def open_structure(parameters)
          type = parameters.type
          check_content(type)
          check_id(parameters.id)
          error("unknown WebCGM APS type") unless ATTRIBUTES.key?(type)
          unless parameters.inheritance.zero?
            error("APS inheritance must be state list")
          end
          @stack << Frame.new(type, @offset, {}, false)
        end

        def check_id(id)
          if id.empty?
            error("missing APS identifier")
          elsif @ids.key?(id)
            error("duplicate APS identifier")
          end
          @ids[id] = true
        end

        def check_content(type = nil)
          parent = @stack.last
          if parent.nil?
            check_picture_content(type)
          elsif !parent.body
            error("content before BEGIN APPLICATION STRUCTURE BODY")
          elsif type && !allowed_child?(parent.type, type)
            error("invalid nesting of APS types")
          end
        end

        def check_picture_content(type)
          layered = type == "layer"
          @layered = layered if @layered.nil?
          if @layered != layered
            error("a layered picture may contain only layers")
          elsif type == "subpara"
            error("subpara requires a para parent")
          end
        end

        def allowed_child?(parent, child)
          case parent
          when "subpara" then false
          when "para" then child == "subpara"
          else %w[grobject para grnode].include?(child)
          end
        end

        def attribute(parameters)
          frame = @stack.last
          unless frame && !frame.body
            return error("APS attribute outside an APS header")
          end

          name = parameters.type
          unless ATTRIBUTES.fetch(frame.type, []).include?(name)
            return error("attribute not permitted for this APS type")
          end

          error("duplicate #{name} APS attribute") if frame.repeated?(name)
          frame.attributes[name] = true
        end

        def begin_body
          frame = @stack.last
          unless frame && !frame.body
            return error("unexpected BEGIN APPLICATION STRUCTURE BODY")
          end

          if frame.type == "layer" && !frame.attributes["layername"]
            error("layer requires a layername attribute")
          end
          frame.body = true
        end

        def close_structure
          frame = @stack.pop
          return error("unmatched END APPLICATION STRUCTURE") unless frame

          error("missing BEGIN APPLICATION STRUCTURE BODY") unless frame.body
        end

        def error(message)
          @error.call(@offset, message)
        end
      end
    end
  end
end
