import os, sys
from importlib.machinery import SourceFileLoader
from importlib.util import module_from_spec, spec_from_loader
from hypothesis import HealthCheck, settings

# importing a script by path would leave a __pycache__ next to it, inside the image's files
sys.dont_write_bytecode = True
ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", "..", ".."))
# CI runs the same examples every time so a red build is reproducible; locally each run explores new ones
PROFILE = settings(max_examples=int(os.environ.get("PROPS_EXAMPLES", 200)), deadline=None, database=None,
                   derandomize=bool(os.environ.get("CI")), suppress_health_check=list(HealthCheck))


def repo_file(path):
    return os.path.join(ROOT, path)


def load_script(name, path):
    """Our scripts have no .py extension, so import them by path."""
    loader = SourceFileLoader(name, repo_file(path))
    mod = module_from_spec(spec_from_loader(name, loader))
    loader.exec_module(mod)
    return mod
