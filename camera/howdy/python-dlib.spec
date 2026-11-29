%global debug_package %{nil}
Name:           python-dlib
Version:        20.0.1
Release:        1.zenbook%{?dist}
Summary:        Python bindings for the dlib toolkit (local build for Howdy)
License:        BSL-1.0
URL:            http://dlib.net
Source0:        dlib-%{version}.tar.gz

BuildRequires:  gcc-c++
BuildRequires:  cmake
BuildRequires:  python3-devel
BuildRequires:  openblas-devel

%description
dlib Python bindings, built with CMake directly (bundled pybind11).

%package -n python3-dlib
Summary:        %{summary}
Provides:       python3dist(dlib) = %{version}
Provides:       python%{python3_version}dist(dlib) = %{version}

%description -n python3-dlib
dlib Python bindings, built with CMake directly (bundled pybind11).

%prep
%autosetup -n dlib-%{version}

%build
cmake -S tools/python -B build \
    -DCMAKE_BUILD_TYPE=Release \
    -DPYTHON_EXECUTABLE=%{python3} \
    -DPython_EXECUTABLE=%{python3} \
    -DCMAKE_LIBRARY_OUTPUT_DIRECTORY=%{_builddir}/dlib-%{version}/pyout \
    -DDLIB_USE_CUDA=OFF \
    -DDLIB_NO_GUI_SUPPORT=ON \
    -DUSE_NEON_INSTRUCTIONS=ON
cmake --build build -j%{_smp_build_ncpus}

%install
install -d %{buildroot}%{python3_sitearch}/dlib
install -m 0755 pyout/_dlib_pybind11*.so %{buildroot}%{python3_sitearch}/
install -m 0644 pyout/dlib/__init__.py %{buildroot}%{python3_sitearch}/dlib/__init__.py
# minimal dist-info so importlib.metadata / pip see the package
install -d %{buildroot}%{python3_sitearch}/dlib-%{version}.dist-info
printf 'Metadata-Version: 2.1\nName: dlib\nVersion: %s\n' %{version} > %{buildroot}%{python3_sitearch}/dlib-%{version}.dist-info/METADATA
echo rpm > %{buildroot}%{python3_sitearch}/dlib-%{version}.dist-info/INSTALLER

%check
PYTHONPATH=%{buildroot}%{python3_sitearch} %{python3} -c "import dlib; print(dlib.__version__ if hasattr(dlib,'__version__') else 'ok')"

%files -n python3-dlib
%license LICENSE.txt
%{python3_sitearch}/_dlib_pybind11*.so
%{python3_sitearch}/dlib/
%{python3_sitearch}/dlib-%{version}.dist-info/
