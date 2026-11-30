/// What a rendering reports while it builds the render tree and paints it, which tests observe to check where a
/// cancelled rendering stops.
package enum RenderingProgress {
  /// Called before each primitive of a filter that a rendering in the task adds to the render tree, or `nil` to
  /// report nothing.
  @TaskLocal package static var onFilterPrimitiveBuilding: (@Sendable () -> Void)?

  /// Called after each primitive of a filter that a rendering in the task runs, or `nil` to report nothing.
  @TaskLocal package static var onFilterPrimitive: (@Sendable () -> Void)?
}
