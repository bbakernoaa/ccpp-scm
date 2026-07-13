# Implementation Plan: CCPP Framework C++ Modernization (Phase 1)

## Overview

This plan implements a native Object-Oriented C++ orchestration driver that replaces the legacy Fortran framework. The implementation proceeds bottom-up: foundational types and memory utilities first, then the polymorphic scheme interface and pipeline, followed by the iso_c_binding bridge layer, capgen-ng C++ emitter, constituent management, build system, and integration wiring.

## Tasks

- [ ] 1. Set up project structure, vendored mdspan, and core types
  - [x] 1.1 Create C++ framework directory structure and CMakeLists.txt skeleton
    - Create `ccpp/framework/src/` and `ccpp/framework/include/ccpp/` directories
    - Create top-level `CMakeLists.txt` with `ccpp_mdspan` INTERFACE library target and `ccpp_core` STATIC library target placeholder
    - Set `cxx_std_17` as the minimum compile feature
    - _Requirements: 4.1, 4.6, 8.1, 8.2_

  - [x] 1.2 Vendor the Kokkos reference mdspan single-header into the project
    - Download and place the single-file `mdspan.hpp` from the `kokkos/mdspan` repository into `ccpp/framework/vendor/mdspan/`
    - Add the include path to the `ccpp_mdspan` INTERFACE target
    - _Requirements: 4.1, 4.2_

  - [x] 1.3 Implement `ccpp_mdspan.hpp` with layout_left aliases and `make_mdspan_left` helper
    - Define `ccpp::mdspan_left<T, Extents>` alias using `layout_left`
    - Define `real64_2d`, `real64_3d`, `real64_4d`, `int32_1d` convenience aliases
    - Implement `make_mdspan_left<T, Rank>(T* data, const std::array<int, Rank>& dims)` template function
    - _Requirements: 4.3, 4.4, 4.5_

  - [ ] 1.4 Write property test for mdspan layout preservation (Property 2)
    - **Property 2: Mdspan Construction Preserves Fortran Memory Layout**
    - Verify `data_handle()` equals input pointer, extents match, and element access matches column-major offset calculation
    - Use RapidCheck to generate random pointers, dimensions (rank 1-4, extents 1-64)
    - **Validates: Requirements 4.3, 4.4, 4.5**

  - [ ] 1.5 Write property test for submdspan slicing (Property 9)
    - **Property 9: Submdspan Slicing Produces Correct 3D View**
    - Verify that 4D-to-3D submdspan slicing produces correct extents and element access
    - Use RapidCheck to generate 4D arrays with random extents and verify slice consistency
    - **Validates: Requirements 5.1**

  - [x] 1.6 Implement `ccpp_kind_map.hpp` with Fortran-to-C++ type mapping
    - Define compile-time map from Fortran kind parameters (REAL64, REAL32, INT32, INT64, character, logical) to C++ types
    - Implement `constexpr` helper for size/alignment verification
    - _Requirements: 1.5_

  - [ ] 1.7 Write property test for kind-type mapping bijection (Property 1)
    - **Property 1: Kind-Type Mapping Bijection**
    - Verify round-trip mapping and size/range equivalence for all supported kinds
    - Use Hypothesis (Python) to test the capgen-ng emitter's kind mapping function
    - **Validates: Requirements 1.5**

- [ ] 2. Checkpoint - Ensure all tests pass
  - Ensure all tests pass, ask the user if questions arise.

- [ ] 3. Implement ContiguousBuffer and pack/unpack logic
  - [ ] 3.1 Implement `ccpp_contiguous_buffer.hpp` and `ccpp_contiguous_buffer.cpp`
    - Implement `ContiguousBuffer<T, SrcMdspan>` template class with `pack()`, `unpack()`, `data()`, and `size()` methods
    - Pack copies strided submdspan data into a contiguous `std::vector<T>` in column-major order
    - Unpack copies contiguous buffer back into the strided destination view
    - _Requirements: 5.2, 5.3, 5.4_

  - [ ] 3.2 Write property test for buffer pack/unpack round-trip (Property 3)
    - **Property 3: Contiguous Buffer Pack/Unpack Round-Trip**
    - Verify `unpack(pack(submdspan(A, :, :, :, k))) == submdspan(A, :, :, :, k)` for all valid indices
    - Use RapidCheck to generate 4D arrays with random values and dimensions, pack/unpack slices
    - **Validates: Requirements 5.3, 5.4**

- [ ] 4. Implement polymorphic scheme interface and pipeline elements
  - [ ] 4.1 Implement `ccpp_scheme_base.hpp` with `SchemeBase` abstract class and `SchemeError` struct
    - Define `SchemeError` struct with `code` and `message` fields
    - Define `SchemeBase` abstract class with virtual methods: `phase_init`, `phase_timestep_init`, `phase_run`, `phase_timestep_final`, `phase_final`, `phase_register`
    - Default implementations return empty `SchemeError{}` (no-op)
    - _Requirements: 9.1, 9.4_

  - [ ] 4.2 Implement `ccpp_scheme_context.hpp` with `SchemeContext` struct
    - Define `SchemeContext` with `col_start`, `col_end`, `thread_idx`, `instance_idx`, host views pointer, suite data pointer, and constituent registry pointer
    - _Requirements: 6.4, 9.4_

  - [ ] 4.3 Implement `ccpp_pipeline_element.hpp` and `ccpp_pipeline_element.cpp`
    - Implement `PipelineElement` abstract base class with `execute(phase, ctx)` pure virtual
    - Implement `SchemeElement` that dispatches to a `SchemeBase*` based on phase name
    - Implement `SubcycleElement` that iterates children N times sequentially
    - _Requirements: 6.1, 6.3, 6.5_

  - [ ] 4.4 Implement `ccpp_group.hpp` and `ccpp_group.cpp`
    - Implement `Group` class owning a vector of `PipelineElement` objects
    - `execute()` iterates elements sequentially, short-circuits on first non-zero error
    - _Requirements: 6.1, 6.3_

  - [ ] 4.5 Implement `ccpp_suite.hpp` and `ccpp_suite.cpp`
    - Implement `Suite` class owning groups and optional init/final schemes
    - `execute_phase()` dispatches to the named group or runs init/final scheme
    - _Requirements: 6.2_

  - [ ] 4.6 Write property test for pipeline execution ordering (Property 4)
    - **Property 4: Pipeline Execution Ordering**
    - Verify schemes execute in exact sequential order, subcycles iterate correctly
    - Use RapidCheck to generate random pipeline structures (N groups, M schemes, subcycle depths) and verify execution trace
    - **Validates: Requirements 6.1, 6.2, 6.3, 6.5**

- [ ] 5. Checkpoint - Ensure all tests pass
  - Ensure all tests pass, ask the user if questions arise.

- [ ] 6. Implement Constituent Registry
  - [ ] 6.1 Implement `ccpp_constituent_registry.hpp` and `ccpp_constituent_registry.cpp`
    - Implement `ConstituentMetadata` struct with name, standard_name, units, dimensions, advected flag, molar_mass, default_value
    - Implement `ConstituentRegistry` class with `declare()`, `bind_storage()`, `get_view()`, `count()`, and `all()` methods
    - `declare()` adds metadata and indexes by name
    - `bind_storage()` associates raw pointer and dimensions with a registered constituent
    - `get_view()` returns an mdspan view for the bound storage
    - _Requirements: 11.1, 11.2, 11.3, 11.4_

  - [ ] 6.2 Write property test for constituent registry round-trip (Property 8)
    - **Property 8: Constituent Registry Round-Trip**
    - Verify metadata survives declare/query cycle with all fields intact, and bound storage produces correct mdspan views
    - Use RapidCheck to generate random constituent metadata sets and storage bindings
    - **Validates: Requirements 11.2, 11.3, 11.4**

- [ ] 7. Implement FrameworkOrchestrator and iso_c_binding bridge layer
  - [ ] 7.1 Implement `ccpp_host_state_descriptor.hpp` with `HostVarDescriptor` and `HostStateDescriptor` structs
    - Define `HostVarDescriptor` with standard_name, data_ptr, dimensions, fortran_type, kind, intent fields
    - Define `HostStateDescriptor` with host_name, variables vector, suite_names vector
    - _Requirements: 2.1, 2.4_

  - [ ] 7.2 Implement `ccpp_framework_orchestrator.hpp` and `ccpp_framework_orchestrator.cpp`
    - Implement `FrameworkOrchestrator` class with `initialize()`, `run()`, `finalize()`, and `constituents()` methods
    - `initialize()` constructs mdspan views from `HostStateDescriptor`, registers suites, invokes scheme registration phases
    - `run()` dispatches to the named suite/group/phase with column range and thread index
    - `finalize()` tears down all suite resources
    - _Requirements: 2.1, 2.2, 2.3, 2.5, 6.4, 11.1_

  - [ ] 7.3 Implement `ccpp_bridge.h` and `ccpp_bridge.cpp` with C-linkage bridge functions
    - Implement `ccpp_framework_init()` that parses host pointers and dimensions, constructs `HostStateDescriptor`, calls orchestrator `initialize()`
    - Implement `ccpp_framework_run()` that calls orchestrator `run()` with suite/group/phase/columns/thread
    - Implement `ccpp_framework_finalize()` that calls orchestrator `finalize()`
    - Wrap all calls in `try { } catch(const std::exception& e) { } catch(...) { }` blocks
    - Copy error messages into the Fortran output buffer (truncate, never overflow)
    - _Requirements: 2.1, 2.2, 2.3, 7.1, 7.2, 7.3, 7.4, 7.5_

  - [ ] 7.4 Implement `ccpp_framework_bridge.F90` Fortran interface module
    - Define the `ccpp_framework_bridge` module with `interface` blocks for `ccpp_framework_init`, `ccpp_framework_run`, `ccpp_framework_finalize`
    - Use `iso_c_binding` types and `bind(C)` attribute on all functions
    - _Requirements: 2.1, 2.2, 2.3_

  - [ ] 7.5 Write property test for exception containment (Property 5)
    - **Property 5: Exception Containment at Language Boundary**
    - Verify that any C++ exception type thrown during execution is caught and returns non-zero fail_flag
    - Use RapidCheck to generate various exception types (std::runtime_error, std::logic_error, unknown) and verify containment
    - **Validates: Requirements 7.2, 7.5**

  - [ ] 7.6 Write property test for successful execution returns zero (Property 6)
    - **Property 6: Successful Execution Returns Zero**
    - Verify that valid configurations with non-erroring schemes always return fail_flag == 0
    - Use RapidCheck with mock schemes that always succeed
    - **Validates: Requirements 7.3**

  - [ ] 7.7 Write property test for error message preservation (Property 7)
    - **Property 7: Error Message Preservation**
    - Verify exception messages are preserved in the output buffer (truncated but never corrupted/empty)
    - Use RapidCheck to generate random exception messages and buffer sizes
    - **Validates: Requirements 7.4**

- [ ] 8. Checkpoint - Ensure all tests pass
  - Ensure all tests pass, ask the user if questions arise.

- [ ] 9. Implement capgen-ng C++ code emitter
  - [ ] 9.1 Implement the C++ emitter module in `capgen/generator/cpp_emitter.py`
    - Create new Python module that receives `ResolvedGroup`, `ResolvedCall`, `ResolvedArg` objects from the existing `suite_resolver.py`
    - Implement kind-type mapping function (Fortran kinds → C++ types)
    - Implement C++ code generation utilities (header guards, namespace wrapping, include generation)
    - _Requirements: 1.1, 1.4, 1.5_

  - [ ] 9.2 Implement proxy wrapper header/source emission in `cpp_emitter.py`
    - For each resolved Fortran scheme, emit a `scheme_proxy_*.hpp` with a class deriving from `SchemeBase`
    - For each scheme, emit a `scheme_proxy_*.cpp` with `extern "C"` declarations for the Fortran symbols and phase method implementations
    - Implement argument marshalling logic: mdspan → raw pointer extraction, scalar pass-by-reference
    - _Requirements: 1.1, 3.1, 3.2, 3.3, 3.4, 3.5, 9.2_

  - [ ] 9.3 Implement metadata-driven contiguity detection and buffer injection
    - Detect when a resolved argument originates from a submdspan slice
    - Check scheme language attribute to determine Fortran vs C++ target
    - For Fortran targets: emit `ContiguousBuffer` pack before call and unpack after call (for inout/out intents)
    - For C++ targets: emit direct submdspan pass
    - _Requirements: 5.2, 5.5, 10.1, 10.2, 10.3, 10.4_

  - [ ] 9.4 Implement suite factory emission in `cpp_emitter.py`
    - Emit `suite_factory_*.cpp` that constructs `Suite`, `Group`, `PipelineElement`, and `SubcycleElement` trees from resolved suite structure
    - Wire up scheme instances into the correct pipeline positions
    - _Requirements: 1.2, 6.1, 6.2, 6.5_

  - [ ] 9.5 Implement host accessor emission in `cpp_emitter.py`
    - Emit `host_accessor.hpp` with typed accessor functions for host variables as mdspan views
    - Map host metadata to mdspan construction calls with correct extents
    - _Requirements: 1.3, 2.4_

  - [ ] 9.6 Write property test for contiguity detection by language (Property 10)
    - **Property 10: Capgen-NG Contiguity Detection by Language**
    - Verify Fortran schemes get pack/unpack code and C++ schemes do not
    - Use Hypothesis (Python) to generate scheme metadata with varying language attributes and submdspan arguments
    - **Validates: Requirements 5.2, 5.5, 10.1, 10.2, 10.3, 10.4**

  - [ ] 9.7 Write property test for proxy wrapper completeness (Property 11)
    - **Property 11: Proxy Wrapper Completeness**
    - Verify N metadata files produce exactly N proxy classes with correct phase methods
    - Use Hypothesis (Python) to generate varying sets of scheme metadata and verify emitter output
    - **Validates: Requirements 3.1, 3.2, 9.2**

- [ ] 10. Checkpoint - Ensure all tests pass
  - Ensure all tests pass, ask the user if questions arise.

- [ ] 11. Implement split build architecture and CMake targets
  - [ ] 11.1 Finalize `CMakeLists.txt` with `ccpp_operational` and `ccpp_offline` targets
    - Define `ccpp_operational` STATIC library linking `ccpp_core` and Fortran scheme objects
    - Define `ccpp_offline` target gated by `CCPP_BUILD_OFFLINE` CMake option
    - `ccpp_offline` links `ccpp_core`, Fortran scheme objects, and nanobind Python module
    - Ensure `ccpp_operational` has zero Python/nanobind dependencies
    - _Requirements: 8.1, 8.2, 8.3, 8.4, 8.5, 8.6_

  - [ ] 11.2 Create nanobind Python bindings source file `src/bindings/ccpp_python_bindings.cpp`
    - Expose `FrameworkOrchestrator` interface through nanobind module
    - Gate compilation with `CCPP_BUILD_OFFLINE` preprocessor/CMake logic
    - _Requirements: 8.3, 8.5_

- [ ] 12. Integration wiring and end-to-end validation
  - [ ] 12.1 Create a mock Fortran scheme for integration testing
    - Implement a minimal Fortran scheme (`mock_scheme.F90`) with `init`, `run`, and `finalize` phases
    - Provide corresponding scheme metadata file
    - _Requirements: 3.1, 9.2_

  - [ ] 12.2 Wire the full pipeline: bridge → orchestrator → suite → group → scheme → proxy
    - Create an integration test that initializes the framework through `ccpp_framework_init`, runs a phase through `ccpp_framework_run`, and finalizes through `ccpp_framework_finalize`
    - Verify the mock scheme is invoked and returns zero fail_flag
    - _Requirements: 2.1, 2.2, 2.3, 2.5, 6.1, 7.3_

  - [ ] 12.3 Create mixed Fortran/C++ scheme pipeline integration test
    - Implement a minimal native C++ scheme deriving from `SchemeBase`
    - Build a suite with both the mock Fortran proxy and the native C++ scheme
    - Verify both execute in correct order through the polymorphic interface
    - _Requirements: 9.3, 9.4, 6.1_

  - [ ] 12.4 Create constituent lifecycle integration test
    - Test register → bind → access → finalize flow through the full pipeline
    - Verify constituent mdspan views are accessible during scheme execution
    - _Requirements: 11.1, 11.2, 11.3, 11.4_

- [ ] 13. Final checkpoint - Ensure all tests pass
  - Ensure all tests pass, ask the user if questions arise.

## Notes

- Tasks marked with `*` are optional and can be skipped for faster MVP
- Each task references specific requirements for traceability
- Checkpoints ensure incremental validation
- Property tests validate universal correctness properties from the design document
- Unit tests validate specific examples and edge cases
- C++ tests use GoogleTest + RapidCheck; Python tests use pytest + Hypothesis
- The vendored mdspan header requires C++17 minimum (compatible with GCC 9+, Intel oneAPI, NVHPC)
- All generated code from capgen-ng targets the same `ccpp::` namespace

## Task Dependency Graph

```json
{
  "waves": [
    { "id": 0, "tasks": ["1.1", "1.2"] },
    { "id": 1, "tasks": ["1.3", "1.6"] },
    { "id": 2, "tasks": ["1.4", "1.5", "1.7", "3.1"] },
    { "id": 3, "tasks": ["3.2", "4.1", "4.2"] },
    { "id": 4, "tasks": ["4.3", "6.1"] },
    { "id": 5, "tasks": ["4.4"] },
    { "id": 6, "tasks": ["4.5", "4.6", "6.2"] },
    { "id": 7, "tasks": ["7.1"] },
    { "id": 8, "tasks": ["7.2"] },
    { "id": 9, "tasks": ["7.3", "7.4"] },
    { "id": 10, "tasks": ["7.5", "7.6", "7.7"] },
    { "id": 11, "tasks": ["9.1"] },
    { "id": 12, "tasks": ["9.2", "9.3"] },
    { "id": 13, "tasks": ["9.4", "9.5"] },
    { "id": 14, "tasks": ["9.6", "9.7"] },
    { "id": 15, "tasks": ["11.1"] },
    { "id": 16, "tasks": ["11.2"] },
    { "id": 17, "tasks": ["12.1"] },
    { "id": 18, "tasks": ["12.2"] },
    { "id": 19, "tasks": ["12.3", "12.4"] }
  ]
}
```
