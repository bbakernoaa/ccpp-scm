# Requirements Document

## Introduction

This document specifies the requirements for Phase 1 of the CCPP Framework C++ Modernization: establishing a native Object-Oriented C++ orchestration driver that replaces the legacy Fortran framework. The modernization uses `ccpp-capgen-ng` as a C++ metadata cross-compiler to emit C++ templates, structs, and proxy wrappers. The Fortran host model connects to the C++ framework through a single `iso_c_binding` entry point, after which all execution proceeds in native C++. Memory interoperability is achieved through a vendored C++23 `mdspan` implementation using `layout_left` to preserve Fortran column-major layouts.

## Glossary

- **Framework_Orchestrator**: The root C++ class responsible for executing the physics pipeline, managing scheme dispatch, and encapsulating error handling.
- **Capgen_NG**: The `ccpp-capgen-ng` Python code generator that reads scheme metadata and emits C++ source artifacts (templates, structs, proxy wrappers) instead of legacy Fortran module text.
- **Proxy_Wrapper**: An auto-generated C++ function that bridges the C++ orchestrator to a legacy Fortran physics scheme via `iso_c_binding`, handling argument marshalling and memory packing.
- **Host_Model**: The Fortran weather/climate model (e.g., UFS, CESM) that owns atmospheric state data and initiates the CCPP physics pipeline.
- **Suite**: An ordered collection of physics groups defined in XML that specifies which schemes execute and in what order.
- **Scheme**: A single physics parameterization routine (e.g., radiation, turbulence) implemented in Fortran or C++.
- **Group**: A subset of schemes within a Suite that share a common calling context and are dispatched together.
- **Mdspan_View**: A C++23 `std::mdspan` object with `layout_left` (column-major) extents, used to map Fortran multi-dimensional arrays into C++ without copying. Backed by the Kokkos reference implementation vendored as a single header file.
- **Submdspan_Slice**: A view produced by `std::submdspan` that extracts a lower-dimensional slice from an Mdspan_View (e.g., a 3D tracer slice from a 4D array).
- **Contiguous_Buffer**: A temporary contiguous memory allocation used to pack strided Submdspan_Slice data before passing it to legacy Fortran schemes that require contiguous memory.
- **Linear_Pipeline**: A synchronous, sequential execution model where schemes run in a strict physical dependency order without parallel DAG scheduling.
- **Build_Target_Operational**: The `libccpp_operational` CMake target containing only Fortran, C++, and optionally Kokkos — no Python dependencies.
- **Build_Target_Offline**: The `libccpp_offline` CMake target that additionally includes `nanobind` bindings for research and testing use.
- **Iso_C_Binding_Interface**: The singular Fortran/C interoperability layer through which the Host_Model initializes and invokes the Framework_Orchestrator.
- **Fail_Flag**: An integer return code passed from the Framework_Orchestrator back to the Host_Model across the language boundary to signal success or failure without unwinding C++ exceptions into Fortran.

## Requirements

### Requirement 1: Capgen-NG C++ Code Emission

**User Story:** As a framework developer, I want capgen-ng to emit C++ templates and structs instead of Fortran module text, so that the generated orchestration code executes natively in C++.

#### Acceptance Criteria

1. WHEN Capgen_NG processes scheme metadata files, THE Capgen_NG SHALL emit C++ header files containing struct definitions for each resolved scheme interface.
2. WHEN Capgen_NG processes suite XML definitions, THE Capgen_NG SHALL emit C++ source files containing suite-level and group-level dispatch logic.
3. WHEN Capgen_NG processes host-model metadata, THE Capgen_NG SHALL emit a C++ header declaring the host variable access interface as typed accessors on an Mdspan_View.
4. THE Capgen_NG SHALL preserve all existing metadata validation and variable resolution logic when emitting C++ artifacts.
5. WHEN Capgen_NG encounters a kind-type mapping, THE Capgen_NG SHALL map the Fortran kind parameter to the corresponding C++ numeric type (e.g., `REAL64` maps to `double`).

### Requirement 2: Singular Iso_C_Binding Interface

**User Story:** As a host model developer, I want a single centralized iso_c_binding entry point connecting my Fortran host to the C++ framework, so that language boundary crossings are minimized and maintenance is simplified.

#### Acceptance Criteria

1. THE Iso_C_Binding_Interface SHALL provide exactly one Fortran-callable initialization function that transfers host state pointers to the Framework_Orchestrator.
2. THE Iso_C_Binding_Interface SHALL provide exactly one Fortran-callable execution function that triggers the Framework_Orchestrator to run a specified Suite phase.
3. THE Iso_C_Binding_Interface SHALL provide exactly one Fortran-callable finalization function that releases C++ framework resources.
4. WHEN the Host_Model calls the initialization function, THE Iso_C_Binding_Interface SHALL accept raw C pointers to host-owned arrays and construct Mdspan_View objects from those pointers.
5. AFTER initialization completes, THE Framework_Orchestrator SHALL execute all scheme dispatch, memory slicing, and pipeline logic entirely in C++ without additional iso_c_binding crossings.

### Requirement 3: C++ Proxy Wrapper Generation for Fortran Schemes

**User Story:** As a framework developer, I want auto-generated C++ proxy wrappers for all active Fortran physics routines, so that the C++ orchestrator can invoke legacy schemes without manual binding code.

#### Acceptance Criteria

1. WHEN Capgen_NG processes an active Fortran scheme, THE Capgen_NG SHALL generate a Proxy_Wrapper function that calls the Fortran routine through iso_c_binding.
2. THE Capgen_NG SHALL generate Proxy_Wrapper functions for 100% of active Fortran physics routines defined in the scheme metadata.
3. WHEN a Proxy_Wrapper receives Mdspan_View arguments, THE Proxy_Wrapper SHALL extract raw pointers from the Mdspan_View and pass them to the Fortran routine with correct dimension ordering.
4. WHEN a Proxy_Wrapper encounters an intent(out) argument, THE Proxy_Wrapper SHALL allocate the output buffer before calling the Fortran routine and map the result back into the corresponding Mdspan_View after the call returns.
5. WHEN a Proxy_Wrapper encounters a scalar argument, THE Proxy_Wrapper SHALL pass the scalar by reference using a C-compatible pointer.

### Requirement 4: Mdspan Memory Mapping

**User Story:** As a framework developer, I want Fortran multi-dimensional arrays mapped via C++23 mdspan with layout_left, so that the C++ framework preserves Fortran column-major memory layout without data copies.

#### Acceptance Criteria

1. THE Framework_Orchestrator SHALL use the Kokkos reference implementation of C++23 mdspan, vendored as a single header file, with zero external runtime dependencies.
2. THE vendored mdspan header SHALL be sourced from the `kokkos/mdspan` repository and consolidated into a single-file distribution for simplified integration.
3. WHEN the Iso_C_Binding_Interface receives a Fortran multi-dimensional array pointer, THE Framework_Orchestrator SHALL construct an Mdspan_View with `layout_left` extents matching the Fortran array dimensions.
4. THE Mdspan_View SHALL preserve the original Fortran column-major memory ordering without performing any data copy or transposition.
5. WHEN the Framework_Orchestrator accesses array elements through an Mdspan_View, THE Mdspan_View SHALL produce identical element ordering to the source Fortran array.
6. THE vendored mdspan implementation SHALL support C++17 as the minimum language standard for backward compatibility with HPC compiler toolchains.

### Requirement 5: Dynamic 4D-to-3D Slicing with Contiguous Packing

**User Story:** As a framework developer, I want dynamic array slicing via submdspan with automatic contiguous packing for Fortran targets, so that legacy schemes receive contiguous memory without cache misses.

#### Acceptance Criteria

1. WHEN the Framework_Orchestrator needs to extract a tracer from a 4D host array, THE Framework_Orchestrator SHALL produce a Submdspan_Slice representing the 3D view of that tracer.
2. WHEN Capgen_NG generates a Proxy_Wrapper targeting a legacy Fortran scheme that receives a sliced array argument, THE Capgen_NG SHALL inject Contiguous_Buffer pack logic before the Fortran call.
3. WHEN a Contiguous_Buffer is packed before a Fortran scheme call, THE Proxy_Wrapper SHALL copy data from the Submdspan_Slice into a contiguous memory allocation preserving element order.
4. WHEN a Fortran scheme call completes and the sliced argument has intent(out) or intent(inout), THE Proxy_Wrapper SHALL unpack the Contiguous_Buffer back into the original Submdspan_Slice.
5. WHEN Capgen_NG generates a Proxy_Wrapper targeting a native C++ scheme, THE Capgen_NG SHALL pass the Submdspan_Slice directly without injecting Contiguous_Buffer logic.

### Requirement 6: Synchronous Linear Pipeline Execution

**User Story:** As a framework developer, I want scheme execution to follow a strict synchronous linear pipeline, so that physical dependencies between parameterizations are respected without race conditions.

#### Acceptance Criteria

1. THE Framework_Orchestrator SHALL execute schemes within a Group in the sequential order defined by the Suite XML.
2. THE Framework_Orchestrator SHALL execute Groups within a Suite phase in the sequential order defined by the Suite XML.
3. THE Framework_Orchestrator SHALL complete execution of one scheme before beginning execution of the next scheme in the pipeline.
4. THE Framework_Orchestrator SHALL implement scheme dispatch using polymorphic C++ classes with a common virtual interface.
5. WHEN a Suite XML defines subcycle elements, THE Framework_Orchestrator SHALL execute the enclosed schemes the specified number of iterations sequentially before proceeding to the next pipeline element.

### Requirement 7: Error Handling Across Language Boundary

**User Story:** As a host model developer, I want the C++ orchestrator to trap errors and return integer fail-flags to Fortran, so that C++ exceptions never unwind across the language boundary causing undefined behavior.

#### Acceptance Criteria

1. WHEN the Framework_Orchestrator executes a Suite phase, THE Framework_Orchestrator SHALL wrap the entire execution in a try-catch block.
2. WHEN a C++ exception is caught during Suite phase execution, THE Framework_Orchestrator SHALL return a non-zero Fail_Flag integer to the Host_Model through the Iso_C_Binding_Interface.
3. WHEN Suite phase execution completes without error, THE Framework_Orchestrator SHALL return a zero Fail_Flag integer to the Host_Model.
4. WHEN a C++ exception is caught, THE Framework_Orchestrator SHALL log the exception message to a diagnostic output before returning the Fail_Flag.
5. THE Framework_Orchestrator SHALL prevent C++ exception propagation beyond the Iso_C_Binding_Interface boundary under all execution paths.

### Requirement 8: Split Build Architecture

**User Story:** As a build system maintainer, I want separate operational and offline CMake targets, so that the HPC production binary remains lean while research builds include Python bindings.

#### Acceptance Criteria

1. THE Build_Target_Operational SHALL compile and link without any Python runtime, nanobind, or interpreter dependencies.
2. THE Build_Target_Operational SHALL include only Fortran source, C++ framework source, and the vendored mdspan headers.
3. THE Build_Target_Offline SHALL include all Build_Target_Operational content plus nanobind bindings for the Framework_Orchestrator interface.
4. WHEN the Build_Target_Operational is compiled, THE build system SHALL produce a shared or static library named `libccpp_operational`.
5. WHEN the Build_Target_Offline is compiled, THE build system SHALL produce a shared or static library named `libccpp_offline`.
6. THE build system SHALL allow selecting between Build_Target_Operational and Build_Target_Offline via a CMake configuration option without modifying source files.

### Requirement 9: Polymorphic Scheme Interface

**User Story:** As a framework developer, I want a polymorphic C++ base class for scheme dispatch, so that new scheme types (Fortran proxy, native C++, Kokkos) can be added without modifying the pipeline logic.

#### Acceptance Criteria

1. THE Framework_Orchestrator SHALL define an abstract base class with virtual methods corresponding to each physics phase (init, timestep_init, run, timestep_final, final).
2. WHEN Capgen_NG generates a Proxy_Wrapper for a Fortran scheme, THE Capgen_NG SHALL emit a concrete class deriving from the abstract base class that implements the virtual methods.
3. WHEN a native C++ scheme is registered, THE Framework_Orchestrator SHALL accept a concrete class deriving from the abstract base class that calls the C++ scheme directly.
4. THE Framework_Orchestrator SHALL invoke schemes exclusively through the abstract base class interface, independent of the underlying implementation language.

### Requirement 10: Capgen-NG Metadata-Driven Contiguity Detection

**User Story:** As a framework developer, I want capgen-ng to automatically detect when sliced arrays target Fortran routines and inject packing logic, so that developers do not manually manage contiguity buffers.

#### Acceptance Criteria

1. WHEN Capgen_NG resolves a scheme argument that originates from a Submdspan_Slice, THE Capgen_NG SHALL determine whether the target scheme is implemented in Fortran or C++.
2. WHEN the target scheme is implemented in Fortran and the argument is a Submdspan_Slice, THE Capgen_NG SHALL emit Contiguous_Buffer pack and unpack code in the generated Proxy_Wrapper.
3. WHEN the target scheme is implemented in C++ and the argument is a Submdspan_Slice, THE Capgen_NG SHALL emit code that passes the Submdspan_Slice directly without packing.
4. THE Capgen_NG SHALL determine the target scheme language from the scheme metadata file language attribute.

### Requirement 11: Suite Registration and Constituent Management

**User Story:** As a host model developer, I want the C++ framework to support scheme registration and constituent management, so that physics schemes can declare and access runtime constituents through the framework.

#### Acceptance Criteria

1. WHEN the Framework_Orchestrator initializes a Suite, THE Framework_Orchestrator SHALL invoke the register phase for each scheme to collect constituent declarations.
2. WHEN a scheme declares constituents during registration, THE Framework_Orchestrator SHALL store constituent metadata (name, dimensions, advection flag) in a constituent registry.
3. WHEN the Host_Model allocates constituent arrays after registration, THE Framework_Orchestrator SHALL construct Mdspan_View objects for each constituent array.
4. WHEN a scheme requests access to a constituent during execution, THE Framework_Orchestrator SHALL provide the corresponding Mdspan_View from the constituent registry.
