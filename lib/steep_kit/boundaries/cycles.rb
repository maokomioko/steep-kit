module SteepKit
  module Boundaries
    # One dependency cycle path per strongly connected component of a package graph.
    class Cycles
      def initialize(graph)
        @graph = graph
        @index = {}
        @low = {}
        @stack = []
        @on_stack = Set.new
        @components = []
      end

      def call
        @graph.keys.sort.each { |node| connect(node) unless @index.key?(node) }
        @components.select { |component| component.size > 1 }.map { |component| path_through(component) }.sort
      end

      private

      def connect(node)
        @index[node] = @low[node] = @index.size
        @stack.push(node)
        @on_stack.add(node)
        @graph.fetch(node, []).each { |next_node| visit(node, next_node) }
        @components << pop_component(node) if @low[node] == @index[node]
      end

      def visit(node, next_node)
        if !@index.key?(next_node)
          connect(next_node)
          @low[node] = [@low[node], @low[next_node]].min
        elsif @on_stack.include?(next_node)
          @low[node] = [@low[node], @index[next_node]].min
        end
      end

      def pop_component(node)
        component = []

        loop do
          popped = @stack.pop
          @on_stack.delete(popped)
          component << popped
          break if popped == node
        end

        component
      end

      def path_through(component)
        start = component.min
        members = component.to_set
        paths = { start => [start] }
        queue = [start]

        until queue.empty?
          node = queue.shift
          closing = step(node, start, members, paths, queue)
          return (paths[closing] + [start]).join(' -> ') if closing
        end
      end

      def step(node, start, members, paths, queue)
        @graph.fetch(node, []).sort.each do |next_node|
          return node if next_node == start
          next if !members.include?(next_node) || paths.key?(next_node)

          paths[next_node] = paths[node] + [next_node]
          queue << next_node
        end

        nil
      end
    end
  end
end
