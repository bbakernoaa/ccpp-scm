# Design Document: CCPP Framework C++ Modernization (Phase 1)

## Overview

This design specifies the architecture for Phase 1 of the CCPP Framework C++ Modernization: replacing the legacy Fortran orchestration layer with a native Object-Oriented C++ driver. The system uses `ccpp-capgen-ng` as a C++ metadata cross-compiler that emits C++ templates, structs, and proxy wrappers from existing scheme/host/suite metadata. The Fortran host model connects through a single `iso_c_binding` entry point, after which all dispatch, memory slicing, and pipeline logic executes in native C++.

The design achieves three strategic goals:

1. **Eliminate per-scheme language crossings** — The host crosses the Fortran/C boundary exactly once at initialization; all subsequent execution is C++.
2. **Preserve Fortran memory semantics** — A vendored C++23 `mdspan` with `layout_left` maps column-major arrays without copies.
3. **Enable future GPU portability** — The polymorphic scheme interface accepts native C++/Kokkos implementations alongside Fortran proxies without pipeline modification.

## Architecture

### System Context

```mermaid
graph TB
    subgraph Host["Fortran Host Model (UFS/CESM)"]
        HostState["Host State Arrays<br/>(column-major Fortran)"]
    end

    subgraph Bridge["iso_c_binding Interface (single entry)"]
        Init["ccpp_framework_init()"]
        Run["ccpp_framework_run()"]
        Final["ccpp_framework_finalize()"]
    end

    subgraph CppFramework["C++ Framework Orchestrator"]
        Orch["FrameworkOrchestrator"]
        Pipeline["Linear Pipeline"]
        Registry["Constituent Registry"]
        SuiteObj["Suite Objects"]
    end

    subgraph Schemes["Physics Scheme Implementations"]
        FortranProxy["Fortran Proxy Wrappers<br/>(auto-generated)"]
        NativeCpp["Native C++ Schemes"]
    end

    subgraph BuildTime["Build-Time Code Generation"]
        CapgenNG["ccpp-capgen-ng"]
        Metadata["Scheme/Host Metadata"]
        SuiteXML["Suite XML Definitions"]
    end

    HostState -->|"raw C pointers (once)"| Init
    Init --> Orch
    Run --> Pipeline
    Final --> Orch

    Orch --> Pipeline
    Pipeline --> FortranProxy
    Pipeline --> NativeCpp

    CapgenNG -->|"emits"| FortranProxy
    CapgenNG -->|"emits"| SuiteObj
    Metadata --> CapgenNG
    SuiteXML --> CapgenNG
```

### Execution Flow

```mermaid
sequenceDiagram
    participant Host as Fortran Host
    participant Bridge as iso_c_binding
    participant Orch as FrameworkOrchestrator
    participant Suite as Suite Pipeline
    participant Group as Group
    participant Scheme as Scheme (Proxy or Native)

    Host->>Bridge: ccpp_framework_init(ptrs, dims, suite_name)
    Bridge->>Orch: construct mdspan views, register suites
    Orch-->>Bridge: return fail_flag=0

    loop Each Timestep
        Host->>Bridge: ccpp_framework_run(phase, group_name)
        Bridge->>Orch: execute(phase, group_name)
        Orch->>Suite: dispatch_phase(phase)
        Suite->>Group: execute_group(group_name)
        loop Each Scheme in Group (sequential)
            Group->>Scheme: run(mdspan_args...)
            Note over Scheme: If Fortran: pack→call→unpack<br/>If C++: pass mdspan directly
            Scheme-->>Group: return
        end
        Group-->>Suite: return
        Suite-->>Orch: return
        Orch-->>Bridge: return fail_flag
        Bridge-->>Host: return integer error code
    end

    Host->>Bridge: ccpp_framework_finalize()
    Bridge->>Orch: teardown
    Orch-->>Bridge: return fail_flag=0
```

## Components and Interfaces

### 1. FrameworkOrchestrator (Root Component)

The central C++ class that owns the execution lifecycle:

```cpp
// ccpp_framework_orchestrator.hpp
#pragma once
#include <string>
#include <unordered_map>
#include <memory>
#include <vector>
#include "ccpp_suite.hpp"
#include "ccpp_constituent_registry.hpp"
#include "ccpp_mdspan.hpp"

namespace ccpp {

class FrameworkOrchestrator {
public:
    /// Initialize: construct mdspan views from host pointers.
    int initialize(const HostStateDescriptor& host_desc);

    /// Execute a suite phase for a named group.
    int run(const std::string& suite_name,
            const std::string& group_name,
            const std::string& phase,
            int col_start, int col_end,
            int thread_idx = 1);

    /// Release all resources.
    int finalize();

    /// Access the constituent registry for a suite.
    ConstituentRegistry& constituents(const std::string& suite_name);

private:
    std::unordered_map<std::string, std::unique_ptr<Suite>> suites_;
    ConstituentRegistry constituent_registry_;
    int last_error_ = 0;
    std::string last_error_msg_;
};

} // namespace ccpp
```

### 2. SchemeBase (Polymorphic Interface)

Abstract base class enabling language-agnostic dispatch:

```cpp
// ccpp_scheme_base.hpp
#pragma once
#include "ccpp_mdspan.hpp"
#include <string>

namespace ccpp {

/// Error state returned from every scheme phase call.
struct SchemeError {
    int code = 0;
    std::string message;
    explicit operator bool() const { return code != 0; }
};

/// Abstract base class for all scheme implementations.
class SchemeBase {
public:
    virtual ~SchemeBase() = default;

    virtual const std::string& name() const = 0;

    /// Physics phase entry points. Default implementations are no-ops
    /// so schemes only override phases they implement.
    virtual SchemeError phase_init(SchemeContext& ctx)           { return {}; }
    virtual SchemeError phase_timestep_init(SchemeContext& ctx)  { return {}; }
    virtual SchemeError phase_run(SchemeContext& ctx)            { return {}; }
    virtual SchemeError phase_timestep_final(SchemeContext& ctx) { return {}; }
    virtual SchemeError phase_final(SchemeContext& ctx)          { return {}; }

    /// Registration phase for constituent declaration.
    virtual SchemeError phase_register(ConstituentRegistry& reg) { return {}; }
};

} // namespace ccpp
```

### 3. FortranProxyScheme (Auto-Generated)

Concrete derived class generated by capgen-ng for each Fortran scheme:

```cpp
// Example: generated ccpp_scheme_mp_thompson.hpp
#pragma once
#include "ccpp_scheme_base.hpp"
#include "ccpp_contiguous_buffer.hpp"

namespace ccpp { namespace generated {

class SchemeProxy_mp_thompson : public SchemeBase {
public:
    const std::string& name() const override {
        static const std::string n = "mp_thompson";
        return n;
    }

    SchemeError phase_run(SchemeContext& ctx) override;
    SchemeError phase_init(SchemeContext& ctx) override;

private:
    // Pack/unpack buffers for strided slices targeting Fortran
    ContiguousBuffer<double> tracer_buf_;
};

}} // namespace ccpp::generated
```

### 4. Suite and Group (Pipeline Structure)

```cpp
// ccpp_suite.hpp
#pragma once
#include <string>
#include <vector>
#include <memory>
#include "ccpp_group.hpp"

namespace ccpp {

class Suite {
public:
    explicit Suite(const std::string& name,
                   std::vector<std::unique_ptr<Group>> groups,
                   SchemeBase* init_scheme = nullptr,
                   SchemeBase* final_scheme = nullptr);

    int execute_phase(const std::string& group_name,
                      const std::string& phase,
                      SchemeContext& ctx);

    const std::string& name() const { return name_; }
    const std::vector<std::unique_ptr<Group>>& groups() const { return groups_; }

private:
    std::string name_;
    std::vector<std::unique_ptr<Group>> groups_;
    SchemeBase* init_scheme_;   // nullable
    SchemeBase* final_scheme_;  // nullable
};

} // namespace ccpp
```

```cpp
// ccpp_group.hpp
#pragma once
#include <string>
#include <vector>
#include <memory>
#include "ccpp_pipeline_element.hpp"

namespace ccpp {

class Group {
public:
    explicit Group(const std::string& name,
                   std::vector<std::unique_ptr<PipelineElement>> elements);

    int execute(const std::string& phase, SchemeContext& ctx);
    const std::string& name() const { return name_; }

private:
    std::string name_;
    std::vector<std::unique_ptr<PipelineElement>> elements_;
};

} // namespace ccpp
```

### 5. PipelineElement (Scheme / Subcycle)

```cpp
// ccpp_pipeline_element.hpp
#pragma once
#include "ccpp_scheme_base.hpp"

namespace ccpp {

/// Base for pipeline items (scheme call or subcycle loop).
class PipelineElement {
public:
    virtual ~PipelineElement() = default;
    virtual SchemeError execute(const std::string& phase, SchemeContext& ctx) = 0;
};

/// A single scheme call site.
class SchemeElement : public PipelineElement {
public:
    explicit SchemeElement(SchemeBase* scheme) : scheme_(scheme) {}
    SchemeError execute(const std::string& phase, SchemeContext& ctx) override;
private:
    SchemeBase* scheme_;  // non-owning; Suite owns the scheme lifetime
};

/// A subcycle loop wrapping child elements.
class SubcycleElement : public PipelineElement {
public:
    SubcycleElement(int loop_count,
                    std::vector<std::unique_ptr<PipelineElement>> children);
    SchemeError execute(const std::string& phase, SchemeContext& ctx) override;
private:
    int loop_count_;
    std::vector<std::unique_ptr<PipelineElement>> children_;
};

} // namespace ccpp
```

### 6. iso_c_binding Interface (Bridge Layer)

```cpp
// ccpp_bridge.h — C-linkage header consumed by the Fortran host
#pragma once
#ifdef __cplusplus
extern "C" {
#endif

/// Initialize the C++ framework. Returns 0 on success.
int ccpp_framework_init(
    const char* suite_name,      // null-terminated suite identifier
    int         num_suites,      // number of suites to register
    void**      host_ptrs,       // array of raw host-state pointers
    const int*  dims,            // flattened dimension metadata
    int         ndims,           // total entries in dims[]
    char*       errmsg,          // output: error message buffer
    int         errmsg_len       // length of errmsg buffer
);

/// Run a suite phase. Returns 0 on success.
int ccpp_framework_run(
    const char* suite_name,
    const char* group_name,
    const char* phase,
    int         col_start,
    int         col_end,
    int         thread_idx,
    char*       errmsg,
    int         errmsg_len
);

/// Finalize and release resources. Returns 0 on success.
int ccpp_framework_finalize(
    char* errmsg,
    int   errmsg_len
);

#ifdef __cplusplus
}
#endif
```

Corresponding Fortran interface module:

```fortran
module ccpp_framework_bridge
  use iso_c_binding
  implicit none

  interface
    integer(c_int) function ccpp_framework_init( &
        suite_name, num_suites, host_ptrs, dims, ndims, &
        errmsg, errmsg_len) bind(C, name='ccpp_framework_init')
      import :: c_int, c_char, c_ptr
      character(c_char), intent(in) :: suite_name(*)
      integer(c_int),    value      :: num_suites
      type(c_ptr),       intent(in) :: host_ptrs(*)
      integer(c_int),    intent(in) :: dims(*)
      integer(c_int),    value      :: ndims
      character(c_char), intent(out):: errmsg(*)
      integer(c_int),    value      :: errmsg_len
    end function

    integer(c_int) function ccpp_framework_run( &
        suite_name, group_name, phase, &
        col_start, col_end, thread_idx, &
        errmsg, errmsg_len) bind(C, name='ccpp_framework_run')
      import :: c_int, c_char
      character(c_char), intent(in) :: suite_name(*)
      character(c_char), intent(in) :: group_name(*)
      character(c_char), intent(in) :: phase(*)
      integer(c_int),    value      :: col_start
      integer(c_int),    value      :: col_end
      integer(c_int),    value      :: thread_idx
      character(c_char), intent(out):: errmsg(*)
      integer(c_int),    value      :: errmsg_len
    end function

    integer(c_int) function ccpp_framework_finalize( &
        errmsg, errmsg_len) bind(C, name='ccpp_framework_finalize')
      import :: c_int, c_char
      character(c_char), intent(out):: errmsg(*)
      integer(c_int),    value      :: errmsg_len
    end function
  end interface
end module ccpp_framework_bridge
```

### 7. Mdspan Memory Layer

```cpp
// ccpp_mdspan.hpp — vendored single-header mdspan + project aliases
#pragma once
#include "vendor/mdspan.hpp"  // Kokkos reference implementation (C++17 compat)

namespace ccpp {

// Column-major (Fortran layout) mdspan aliases
template<typename T, typename Extents>
using mdspan_left = std::experimental::mdspan<T, Extents,
                        std::experimental::layout_left>;

// Common physics array types
using real64_2d = mdspan_left<double, std::experimental::dextents<int, 2>>;
using real64_3d = mdspan_left<double, std::experimental::dextents<int, 3>>;
using real64_4d = mdspan_left<double, std::experimental::dextents<int, 4>>;
using int32_1d  = mdspan_left<int,    std::experimental::dextents<int, 1>>;

/// Construct an mdspan from a raw Fortran pointer and dimensions.
template<typename T, size_t Rank>
auto make_mdspan_left(T* data, const std::array<int, Rank>& dims);

} // namespace ccpp
```

### 8. Contiguous Buffer (Pack/Unpack)

```cpp
// ccpp_contiguous_buffer.hpp
#pragma once
#include <vector>
#include "ccpp_mdspan.hpp"

namespace ccpp {

/// Pack a strided submdspan into a contiguous buffer for Fortran interop.
template<typename T, typename SrcMdspan>
class ContiguousBuffer {
public:
    /// Pack source view into internal contiguous storage.
    void pack(const SrcMdspan& src);

    /// Unpack internal buffer back into the strided destination view.
    void unpack(SrcMdspan& dst) const;

    /// Raw pointer to contiguous data (for passing to Fortran).
    T* data() { return buffer_.data(); }
    const T* data() const { return buffer_.data(); }

    /// Number of elements.
    size_t size() const { return buffer_.size(); }

private:
    std::vector<T> buffer_;
};

} // namespace ccpp
```

### 9. Constituent Registry

```cpp
// ccpp_constituent_registry.hpp
#pragma once
#include <string>
#include <vector>
#include <unordered_map>
#include "ccpp_mdspan.hpp"

namespace ccpp {

struct ConstituentMetadata {
    std::string name;
    std::string standard_name;
    std::string units;
    std::vector<std::string> dimensions;  // e.g. {"horizontal_dimension", "vertical_layer_dimension"}
    bool advected = false;
    double molar_mass = 0.0;
    double default_value = 0.0;
};

class ConstituentRegistry {
public:
    /// Register a constituent during scheme registration phase.
    void declare(const ConstituentMetadata& meta);

    /// Bind host-allocated storage to a constituent after registration.
    void bind_storage(const std::string& name, double* data,
                      const std::array<int, 3>& dims);

    /// Retrieve an mdspan view for a constituent during execution.
    real64_3d get_view(const std::string& name) const;

    /// Number of registered constituents.
    size_t count() const { return entries_.size(); }

    /// Iterate all metadata.
    const std::vector<ConstituentMetadata>& all() const { return entries_; }

private:
    std::vector<ConstituentMetadata> entries_;
    std::unordered_map<std::string, size_t> name_index_;
    std::unordered_map<std::string, double*> storage_;
    std::unordered_map<std::string, std::array<int, 3>> storage_dims_;
};

} // namespace ccpp
```

### 10. Capgen-NG C++ Emission Pipeline

```mermaid
graph LR
    Meta["Scheme .meta files"] --> Parser["Metadata Parser<br/>(existing)"]
    SuiteXML["Suite .xml"] --> SuiteParser["Suite XML Parser<br/>(existing)"]
    Host["Host .meta files"] --> HostParser["Host Parser<br/>(existing)"]

    Parser --> Resolver["Variable Resolver<br/>(existing)"]
    SuiteParser --> Resolver
    HostParser --> Resolver

    Resolver --> CppEmitter["C++ Code Emitter<br/>(new)"]

    CppEmitter --> SchemeHeaders["scheme_proxy_*.hpp"]
    CppEmitter --> SchemeImpl["scheme_proxy_*.cpp"]
    CppEmitter --> SuiteFactory["suite_factory_*.cpp"]
    CppEmitter --> HostAccessor["host_accessor.hpp"]
    CppEmitter --> KindMap["ccpp_kind_map.hpp"]
```

The C++ emitter is a new generator module in `capgen/generator/` that:

1. Reads the same `ResolvedGroup`, `ResolvedCall`, `ResolvedArg` objects produced by the existing `suite_resolver.py`.
2. Emits C++ instead of Fortran:
   - **scheme_proxy_*.hpp/cpp** — One concrete `SchemeBase` subclass per scheme, with the `extern "C"` declaration for the Fortran symbol.
   - **suite_factory_*.cpp** — Constructs Suite/Group/PipelineElement trees from the resolved suite structure.
   - **host_accessor.hpp** — Typed accessors for host variables as mdspan views.
   - **ccpp_kind_map.hpp** — Maps Fortran kind parameters to C++ types.

### 11. Build System (CMake)

```cmake
# ccpp/framework/CMakeLists.txt (new C++ targets)

option(CCPP_BUILD_OFFLINE "Build libccpp_offline with nanobind Python bindings" OFF)

# --- Vendored mdspan header ---
add_library(ccpp_mdspan INTERFACE)
target_include_directories(ccpp_mdspan INTERFACE
    $<BUILD_INTERFACE:${CMAKE_CURRENT_SOURCE_DIR}/vendor/mdspan>)
target_compile_features(ccpp_mdspan INTERFACE cxx_std_17)

# --- Core C++ framework (always built) ---
add_library(ccpp_core STATIC
    src/ccpp_framework_orchestrator.cpp
    src/ccpp_bridge.cpp
    src/ccpp_suite.cpp
    src/ccpp_group.cpp
    src/ccpp_pipeline_element.cpp
    src/ccpp_constituent_registry.cpp
    src/ccpp_contiguous_buffer.cpp
    ${CAPGEN_GENERATED_CPP_FILES}
)
target_link_libraries(ccpp_core PUBLIC ccpp_mdspan)
target_compile_features(ccpp_core PUBLIC cxx_std_17)

# --- Operational target: C++/Fortran only ---
add_library(ccpp_operational STATIC)
target_link_libraries(ccpp_operational PUBLIC ccpp_core)
# Link Fortran scheme objects
target_link_libraries(ccpp_operational PUBLIC ${FORTRAN_SCHEME_OBJECTS})

# --- Offline target: adds nanobind Python bindings ---
if(CCPP_BUILD_OFFLINE)
    find_package(Python REQUIRED COMPONENTS Interpreter Development.Module)
    find_package(nanobind REQUIRED)

    nanobind_add_module(ccpp_offline_py
        src/bindings/ccpp_python_bindings.cpp
    )
    target_link_libraries(ccpp_offline_py PRIVATE ccpp_core)

    add_library(ccpp_offline STATIC)
    target_link_libraries(ccpp_offline PUBLIC ccpp_core)
    # ccpp_offline includes everything from operational plus binding support
    target_link_libraries(ccpp_offline PUBLIC ${FORTRAN_SCHEME_OBJECTS})
endif()
```

## Data Models

### Kind-Type Mapping

| Fortran Kind | C++ Type | Notes |
|---|---|---|
| `REAL64` / `kind_phys` | `double` | Default physics precision |
| `REAL32` | `float` | 32-bit physics builds |
| `INT32` | `int32_t` | Standard integer |
| `INT64` | `int64_t` | Extended integer |
| `character(len=N)` | `std::array<char, N>` | Fixed-length strings |
| `logical` | `int32_t` | Fortran logical as C int (0/1) |

### SchemeContext (Runtime Data Bag)

```cpp
// ccpp_scheme_context.hpp
namespace ccpp {

/// Per-call context passed to every scheme phase.
struct SchemeContext {
    int col_start;       // horizontal_loop_begin
    int col_end;         // horizontal_loop_end
    int thread_idx;      // thread_number (1-based)
    int instance_idx;    // instance_number (1-based)

    // Host state views (set during init, valid for framework lifetime)
    HostStateViews* host_views = nullptr;

    // Suite-owned interstitial data
    void* suite_data = nullptr;

    // Constituent registry reference
    ConstituentRegistry* constituents = nullptr;
};

} // namespace ccpp
```

### HostStateDescriptor (Initialization Payload)

```cpp
// ccpp_host_state_descriptor.hpp
namespace ccpp {

/// Describes one host variable's storage for bridge-layer construction.
struct HostVarDescriptor {
    std::string standard_name;
    void* data_ptr;
    std::vector<int> dimensions;   // column-major extents
    std::string fortran_type;      // "real", "integer", "character"
    std::string kind;              // "kind_phys", "REAL64", etc.
    std::string intent;            // "in", "out", "inout"
};

/// Full host state descriptor passed during initialization.
struct HostStateDescriptor {
    std::string host_name;
    std::vector<HostVarDescriptor> variables;
    std::vector<std::string> suite_names;
};

} // namespace ccpp
```

### Suite XML → C++ Mapping

| XML Element | C++ Class | Behavior |
|---|---|---|
| `<suite>` | `Suite` | Owns groups, optional init/final scheme |
| `<group>` | `Group` | Owns pipeline elements, executes sequentially |
| `<scheme>` | `SchemeElement` → `SchemeBase*` | Single dispatch point |
| `<subcycle loop="N">` | `SubcycleElement` | Iterates children N times |
| `<init>` | Suite-level `SchemeBase*` | Called once at suite init |
| `<final>` | Suite-level `SchemeBase*` | Called once at suite finalize |

### Error Handling Flow

```mermaid
graph TD
    A[Fortran Host calls ccpp_framework_run] --> B[Bridge layer enters C++]
    B --> C{try block}
    C -->|normal| D[Pipeline executes schemes]
    D --> E{SchemeError.code != 0?}
    E -->|yes| F[Copy error message to output buffer]
    F --> G[Return non-zero fail_flag]
    E -->|no| H[Return 0]
    C -->|exception caught| I[Log exception to stderr]
    I --> J[Copy exception.what to error buffer]
    J --> G
    C -->|unknown exception| K[Set generic error message]
    K --> G
```



## Correctness Properties

*A property is a characteristic or behavior that should hold true across all valid executions of a system — essentially, a formal statement about what the system should do. Properties serve as the bridge between human-readable specifications and machine-verifiable correctness guarantees.*

### Property 1: Kind-Type Mapping Bijection

*For any* valid Fortran kind parameter in the supported set (REAL64, REAL32, INT32, INT64), mapping to the corresponding C++ type and mapping back SHALL produce the original Fortran kind parameter. Furthermore, *for any* kind parameter, the mapped C++ type SHALL have identical size and numeric range.

**Validates: Requirements 1.5**

### Property 2: Mdspan Construction Preserves Fortran Memory Layout

*For any* raw pointer to a multi-dimensional array with column-major (Fortran) ordering and *for any* valid dimension set (rank 1 through 4, extents ≥ 1), constructing an `mdspan<T, dextents<int, Rank>, layout_left>` SHALL:
- Set `data_handle()` identical to the input pointer (zero copy)
- Set `extent(i)` matching the input dimension at position i
- Produce element access `mdspan(i0, i1, ..., iN)` that returns the same value as offset-based access using column-major indexing: `ptr[i0 + i1*d0 + i2*d0*d1 + ...]`

**Validates: Requirements 2.4, 4.3, 4.4, 4.5**

### Property 3: Contiguous Buffer Pack/Unpack Round-Trip

*For any* 4D `mdspan<double, dextents<int,4>, layout_left>` array and *for any* valid tracer index, packing the `submdspan` 3D slice into a `ContiguousBuffer` and then unpacking back into the original strided view SHALL reproduce the original data at every element position. Formally: `unpack(pack(submdspan(A, :, :, :, k))) == submdspan(A, :, :, :, k)` for all valid indices.

**Validates: Requirements 5.3, 5.4**

### Property 4: Pipeline Execution Ordering

*For any* Suite XML definition containing N groups with M schemes (including nested subcycles with loop count L), executing a phase on the pipeline SHALL:
- Invoke schemes within each group in the exact sequential order defined by the XML
- Invoke groups in the exact sequential order defined by the XML
- Execute subcycled schemes exactly L times before proceeding to the next pipeline element

No scheme execution may overlap with another in time.

**Validates: Requirements 6.1, 6.2, 6.3, 6.5**

### Property 5: Exception Containment at Language Boundary

*For any* C++ exception type (including `std::exception` subtypes and unknown exceptions) thrown at any depth within the pipeline execution, the `iso_c_binding` bridge layer SHALL:
- Catch the exception before it crosses the language boundary
- Return a non-zero integer fail_flag to the Fortran caller
- Never allow exception propagation into Fortran execution

**Validates: Requirements 7.2, 7.5**

### Property 6: Successful Execution Returns Zero

*For any* valid suite configuration with schemes that complete without error (no exceptions, no non-zero error codes), the bridge layer SHALL return a fail_flag value of exactly zero to the Fortran caller.

**Validates: Requirements 7.3**

### Property 7: Error Message Preservation

*For any* C++ exception with a non-empty `what()` message thrown during pipeline execution, the error message copied into the Fortran output buffer SHALL contain the exception's message text (truncated to buffer length if necessary, but never corrupted or empty when the original was non-empty).

**Validates: Requirements 7.4**

### Property 8: Constituent Registry Round-Trip

*For any* set of constituent metadata declarations (varying names, dimension lists, advection flags, and molar masses), registering them into the `ConstituentRegistry` and subsequently querying by name SHALL return metadata with all fields identical to the original declaration. Furthermore, after binding host-allocated storage with matching dimensions, `get_view(name)` SHALL return an mdspan view whose `data_handle()` points to the bound storage and whose extents match the declared dimensions.

**Validates: Requirements 11.2, 11.3, 11.4**

### Property 9: Submdspan Slicing Produces Correct 3D View

*For any* 4D host array with extents (ncol, nlay, nblk, ntracers) where all extents ≥ 1, and *for any* valid tracer index k in [0, ntracers), applying `submdspan` to fix the 4th dimension at k SHALL produce a 3D view with extents (ncol, nlay, nblk) where accessing element (i, j, m) in the slice returns the same value as accessing element (i, j, m, k) in the original 4D array.

**Validates: Requirements 5.1**

### Property 10: Capgen-NG Contiguity Detection by Language

*For any* scheme with a declared language attribute and *for any* argument that originates from a submdspan slice:
- If `language == "Fortran"`, the generated proxy wrapper code SHALL contain contiguous buffer pack/unpack logic
- If `language == "C++"`, the generated proxy wrapper code SHALL NOT contain contiguous buffer pack/unpack logic

The decision is determined exclusively by the scheme metadata language attribute.

**Validates: Requirements 5.2, 5.5, 10.1, 10.2, 10.3, 10.4**

### Property 11: Proxy Wrapper Completeness

*For any* set of N active Fortran scheme metadata files provided to capgen-ng, the emitter SHALL produce exactly N proxy wrapper classes, each deriving from `SchemeBase` and implementing virtual methods for the phases declared in that scheme's metadata.

**Validates: Requirements 3.1, 3.2, 9.2**

## Error Handling

### Strategy

The error handling architecture follows a layered approach designed to prevent C++ exceptions from crossing the `iso_c_binding` boundary while providing actionable diagnostic information back to the Fortran host.

### Error Categories

| Category | Source | Handling |
|---|---|---|
| **Scheme error** | Fortran scheme returns non-zero `errflg` | Captured by proxy wrapper, propagated as `SchemeError` up the pipeline; short-circuits remaining schemes in the group |
| **C++ exception** | `std::exception` or derived | Caught in bridge layer try-catch; message logged to stderr; non-zero fail_flag returned |
| **Unknown exception** | Non-std exception (`catch(...)`) | Caught with generic message "Unknown C++ exception"; non-zero fail_flag returned |
| **Initialization error** | Invalid pointers, dimension mismatch | Detected during mdspan construction; returned as init fail_flag before any execution begins |
| **Constituent error** | Missing constituent, unbound storage | Detected during registry lookup; propagated as `SchemeError` |

### Error Propagation Path

```
Scheme (Fortran errflg or C++ exception)
  → ProxyWrapper / SchemeElement
    → Group (short-circuits remaining schemes)
      → Suite (propagates to bridge)
        → Bridge try-catch
          → Copy message to Fortran buffer
            → Return non-zero int to Host
```

### Design Decisions

1. **No C++ exceptions cross the boundary** — The bridge layer uses a comprehensive `try { ... } catch(const std::exception& e) { ... } catch(...) { ... }` pattern.
2. **Short-circuit on first error** — Once a scheme returns a non-zero error, remaining schemes in the group are skipped. This preserves the Fortran framework's existing behavior.
3. **Error message buffer** — The Fortran caller provides a fixed-length character buffer. The bridge truncates (never overflows) the C++ message to fit.
4. **Diagnostic logging** — In addition to the fail_flag, the bridge writes the full exception message to `stderr` (Fortran `error_unit` equivalent) before returning, ensuring diagnostics are available even if the Fortran buffer is too small.

## Testing Strategy

### Testing Approach

The testing strategy employs a dual approach:

1. **Property-based tests** — Verify universal invariants across randomized inputs (minimum 100 iterations per property)
2. **Example-based unit tests** — Verify specific scenarios, edge cases, and integration points

### Property-Based Testing

**Library:** [fast-check](https://github.com/dubzzz/fast-check) (for TypeScript/JS generator testing of capgen-ng Python output) or [RapidCheck](https://github.com/emil-e/rapidcheck) (for C++ runtime tests of mdspan/buffer/pipeline).

Since the core framework is C++, RapidCheck is the primary PBT library. For the capgen-ng Python emitter tests, Hypothesis (Python) is used.

**Configuration:**
- Minimum 100 iterations per property test
- Each test is tagged with: `Feature: cpp-bridge-framework, Property {N}: {description}`

**Property tests to implement:**

| Property | Library | Module Under Test |
|---|---|---|
| P1: Kind-type bijection | Hypothesis | `capgen/generator/cpp_emitter.py` |
| P2: Mdspan layout preservation | RapidCheck | `ccpp_mdspan.hpp` |
| P3: Buffer pack/unpack round-trip | RapidCheck | `ccpp_contiguous_buffer.hpp` |
| P4: Pipeline ordering | RapidCheck | `ccpp_group.cpp`, `ccpp_suite.cpp` |
| P5: Exception containment | RapidCheck | `ccpp_bridge.cpp` |
| P6: Successful execution → zero | RapidCheck | `ccpp_bridge.cpp` |
| P7: Error message preservation | RapidCheck | `ccpp_bridge.cpp` |
| P8: Constituent registry round-trip | RapidCheck | `ccpp_constituent_registry.cpp` |
| P9: Submdspan slicing | RapidCheck | `ccpp_mdspan.hpp` |
| P10: Language-based contiguity detection | Hypothesis | `capgen/generator/cpp_emitter.py` |
| P11: Proxy wrapper completeness | Hypothesis | `capgen/generator/cpp_emitter.py` |

### Example-Based Unit Tests

| Area | Tests |
|---|---|
| Bridge interface | Verify exactly 3 functions (init/run/finalize) are exported |
| Scalar pass-by-reference | Test int, double, float, logical scalars across the boundary |
| SchemeBase phases | Verify all 5 virtual methods exist and default to no-op |
| Build targets | Verify `libccpp_operational` links without Python; `libccpp_offline` includes nanobind |
| CMake option | Verify `CCPP_BUILD_OFFLINE` toggle builds correct target |
| Registration phase | Verify all schemes' `phase_register` is called during suite init |

### Integration Tests

| Scenario | Validates |
|---|---|
| Full pipeline with mock Fortran scheme | End-to-end: init → run → finalize through real bridge layer |
| Mixed Fortran/C++ scheme pipeline | Polymorphic dispatch with language-specific memory handling |
| Multi-suite registration | Multiple suites with overlapping schemes |
| Constituent lifecycle | Register → bind → access → finalize |
| Error recovery | Scheme failure mid-pipeline with correct cleanup |

### Test Infrastructure

- **C++ tests:** GoogleTest + RapidCheck, compiled as part of the framework build (`ctest`)
- **Python tests:** pytest + Hypothesis, testing capgen-ng emitter logic
- **CI integration:** Tests run in the existing GitHub Actions workflow with C++17 compiler matrix (GCC 9+, Intel oneAPI, NVHPC)
