"""Tests tools/recipes.py with canned API answers. No network needed.

Needs `pip install lupa`. Run with: python3 tests/test_recipes.py
"""
import importlib.util
import os
import pathlib
import tempfile

from lupa import lua51

ROOT = pathlib.Path(__file__).resolve().parent.parent
spec = importlib.util.spec_from_file_location("recipes", ROOT / "tools" / "recipes.py")
recipes = importlib.util.module_from_spec(spec)
spec.loader.exec_module(recipes)

API = {
    "/data/wow/profession/index": {"professions": [
        {"id": 197, "name": "Tailoring"}, {"id": 393, "name": "Skinning"},
        {"id": 2933, "name": "Test Profession [DNT]"}]},
    "/data/wow/profession/197": {"skill_tiers": [{"id": 2948}]},
    "/data/wow/profession/393": {"skill_tiers": [{"id": 1}]},
    "/data/wow/profession/393/skill-tier/1": {"categories": []},
    "/data/wow/profession/197/skill-tier/2948": {"categories": [
        {"recipes": [{"id": 2359}, {"id": 2360}]}, {"recipes": [{"id": 7}, {"id": 8}]}]},
    "/data/wow/recipe/2359": {"id": 2359, "crafted_item": {"id": 2996},
                              "reagents": [{"reagent": {"id": 2589}, "quantity": 2}],
                              "crafted_quantity": {"value": 1.0}},
    "/data/wow/recipe/2360": {"id": 2360, "horde_crafted_item": {"id": 2570},
                              "reagents": [{"reagent": {"id": 2996}, "quantity": 1},
                                           {"reagent": {"id": 2320}, "quantity": 1}],
                              "crafted_quantity": {"minimum": 1, "maximum": 2}},
    "/data/wow/recipe/7": {"id": 7, "reagents": [{"reagent": {"id": 1}, "quantity": 1}]},  # makes no item
}


def main():
    recipes.fetch = lambda token, path, tries=4: API.get(path)
    found = recipes.collect("token")
    assert [p["name"] for p in found] == ["Tailoring"], "professions with nothing to make are left out"
    assert found[0]["recipes"] == [
        (2359, 2996, 1.0, [(2589, 2)]), (2360, 2570, 1.5, [(2996, 1), (2320, 1)])]
    assert recipes.encode(found[0]["recipes"]) == "2359,2996,1,2589:2;2360,2570,1.5,2996:1,2320:1"
    assert recipes.reduce_recipe(None) is None

    with tempfile.TemporaryDirectory() as folder:
        path = os.path.join(folder, "Recipes.lua")
        recipes.write_lua(path, found)
        lua = lua51.LuaRuntime()
        lua.execute(open(path).read())
        data = lua.globals().MagpieRecipes
        assert data.version == 1 and data.professions[1].id == 197
        assert data.professions[1].name == "Tailoring" and data.professions[1].count == 2
        assert "Blizzard" in open(path).read()
    print("recipes: all checks passed")


if __name__ == "__main__":
    main()
